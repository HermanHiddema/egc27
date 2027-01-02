require "test_helper"
require "ostruct"
require_relative "../support/product_adjustment_records"

class ProductAdjustmentConcurrencyTest < ActiveSupport::TestCase
  include ProductAdjustmentRecords
  self.use_transactional_tests = false
  parallelize(workers: 1)

  setup do
    @product_id = products(:two).id
    @admin_id = users(:admin).id
    product = Product.find(@product_id)
    context = ProductInitialSnapshot.capture(order: product.order, order_snapshot: PaymentOrderSnapshot.capture(product.order))
    snapshot = context.fetch(@product_id.to_s).merge("payment" => { "id" => payments(:paid_payment).id }, "snapshot_created_at" => Time.current.iso8601)
    ProductAdjustment.create!(product_id: @product_id, sequence: 0, adjustment_type: "initial_state", status: "applied", new_state: snapshot)
    properties = snapshot.fetch("product_properties")
    @previous_state = { product_properties: properties }
    @new_state = { product_properties: properties.merge("attendance_option" => "all_events") }
  end

  teardown do
    # Applied records are deliberately undeletable; TRUNCATE only this test table.
    ActiveRecord::Base.connection.execute("TRUNCATE TABLE product_adjustments RESTART IDENTITY")
    (@created_audit_items || {}).each do |type, ids|
      PaperTrail::Version.where(item_type: type, item_id: ids).delete_all
    end
  end

  test "concurrent allocations serialize per product" do
    ready = Queue.new
    start = Queue.new
    results = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          adjustment = ProductAdjustment.create_next!(product: Product.find(@product_id), adjustment_type: "change",
            status: "applied", admin: User.find(@admin_id), effective_date: Date.current,
            previous_state: @previous_state, new_state: @new_state)
          results << adjustment.sequence
        rescue StandardError => e
          results << e
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    threads.each(&:join)
    values = 2.times.map { results.pop }
    assert values.all? { |value| value.is_a?(Integer) }, values.inspect
    assert_equal [1, 2], values.sort
  end

  test "concurrent cancellation and downgrade previews can only apply one entitlement change" do
    product = products(:four)
    capture_initial_state(product)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    date = Date.new(2027, 3, 15)
    cancel = workflow.confirmation_for(workflow.preview(type: "cancellation", effective_date: date))
    change = workflow.confirmation_for(workflow.preview(type: "change", effective_date: date, changes: { attendance_option: "weekend_only" }))
    @created_audit_items = { "Product" => product.id }

    results = concurrently_apply(product, [cancel, change])
    assert_equal 1, results.grep(ProductAdjustment).size
    assert_equal 1, results.grep(ProductAdjustmentWorkflow::Invalid).size
    assert_equal [0, 1], product.product_adjustments.reload.map(&:sequence)
    adjustment = results.grep(ProductAdjustment).sole
    if adjustment.adjustment_type == "cancellation"
      assert product.reload.canceled?
      assert_equal "all_events", product.productable.reload.attendance_option
    else
      assert_not product.reload.canceled?
      assert_equal "weekend_only", product.productable.reload.attendance_option
    end
  end

  test "simultaneous replay of a cancellation preview creates exactly one adjustment" do
    product = Product.find(@product_id)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    token = workflow.confirmation_for(workflow.preview(type: "cancellation", effective_date: Date.new(2027, 7, 1)))
    @created_audit_items = { "Product" => product.id }

    results = concurrently_apply(product, [token, token])
    assert_equal 1, results.grep(ProductAdjustment).size
    assert_equal 1, results.grep(ProductAdjustmentWorkflow::Invalid).size
    assert product.reload.canceled?
    assert_equal [0, 1], product.product_adjustments.reload.map(&:sequence)
  end

  test "confirmation applies the expected refund while a concurrent writer changes the Payment" do
    product = Product.find(@product_id)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    preview = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 3, 15))
    token = workflow.confirmation_for(preview)
    payment_started = Queue.new
    allow_payment_commit = Queue.new
    @created_audit_items = { "Payment" => payments(:paid_payment).id, "Product" => product.id }

    writer = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        payment = Payment.find(payments(:paid_payment).id)
        payment.order.with_lock do
          payment.update!(amount_refunded_cents: 500)
          payment_started << true
          allow_payment_commit.pop
        end
      end
    end
    payment_started.pop
    confirmation = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { workflow.apply!(token) }
    end
    allow_payment_commit << true
    writer.value
    assert_equal preview.refund_cents, confirmation.value.refund_cents
    assert_equal 500, payments(:paid_payment).reload.amount_refunded_cents
    assert_equal [0, 1], product.product_adjustments.reload.map(&:sequence)
    assert product.reload.canceled?
  end

  test "confirmation can finish while settlement sync locks an unlinked Payment for deduction replacement" do
    product = Product.find(@product_id)
    payment = payments(:paid_payment)
    original_refunded_cents = payment.amount_refunded_cents
    payment.update_columns(amount_refunded_cents: 500)
    assert_nil payment.settlement_id

    settlement = Settlement.create!(mollie_settlement_id: "stl_adjustment_deductions", status: "paidout")
    old_refund = settlement.refunds.create!(payment:, mollie_payment_id: payment.mollie_payment_id,
      mollie_refund_id: "re_adjustment_old", status: "refunded", amount_cents: 500)
    replacement = { mollie_payment_id: payment.mollie_payment_id, mollie_refund_id: "re_adjustment_new",
      status: "refunded", amount_cents: 500 }
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    preview = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 3, 15))
    token = workflow.confirmation_for(preview)

    sync_locked = Queue.new
    resume_sync = Queue.new
    sync = MollieSettlementSync.new(token: "access_test")
    sync.define_singleton_method(:settlement_payments) { |_id| [] }
    sync.define_singleton_method(:settlement_refunds) { |_id| [replacement] }
    sync.define_singleton_method(:settlement_chargebacks) { |_id| [] }
    sync.define_singleton_method(:sync_deductions) do |*arguments|
      # Pause before the refund writes can take any foreign-key locks.
      if arguments[1] == Refund
        sync_locked << true
        raise "Timed out waiting to replace the refund" unless resume_sync.pop(timeout: 15)
      end
      super(*arguments)
    end
    remote = Mollie::Settlement.new({ "id" => settlement.mollie_settlement_id, "status" => "paidout",
      "amount" => { "value" => "48.00", "currency" => "EUR" } })
    @created_audit_items = { "Product" => product.id }

    sync_thread = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { sync.send(:sync_settlement, remote) }
    end
    assert sync_locked.pop(timeout: 5), "Settlement sync did not reach deduction replacement"

    confirmation_thread = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { workflow.apply!(token) }
    end
    assert confirmation_thread.join(5), "Adjustment confirmation waited for the settlement Payment lock"
    assert_equal preview.refund_cents, confirmation_thread.value.refund_cents

    resume_sync << true
    assert sync_thread.join(5), "Settlement sync did not finish"
    assert_equal 0, sync_thread.value
    assert_not Refund.exists?(old_refund.id)
    assert_equal payment, settlement.refunds.find_by!(mollie_refund_id: "re_adjustment_new").payment
    assert_nil payment.reload.settlement_id
    assert_equal 500, payment.amount_refunded_cents
    assert_equal 1, product.product_adjustments.actual_adjustments.count
    assert product.reload.canceled?
  ensure
    resume_sync&.push(true)
    sync_thread&.join
    confirmation_thread&.join
    settlement&.destroy!
    payment&.update_columns(amount_refunded_cents: original_refunded_cents)
  end

  private def concurrently_apply(product, tokens)
    ready = Queue.new
    start = Queue.new
    threads = tokens.map do |token|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          workflow = ProductAdjustmentWorkflow.new(product: Product.find(product.id), admin: User.find(@admin_id))
          ready << true
          start.pop
          workflow.apply!(token)
        end
      rescue ProductAdjustmentWorkflow::Invalid => error
        error
      end
    end
    tokens.size.times { ready.pop }
    tokens.size.times { start << true }
    threads.map(&:value)
  end

  test "concurrent pending adjustments leave only one unresolved record" do
    ready = Queue.new
    start = Queue.new
    results = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          adjustment = ProductAdjustment.create_next!(product: Product.find(@product_id), adjustment_type: "change",
            status: "pending", admin: User.find(@admin_id), effective_date: Date.current)
          results << adjustment.sequence
        rescue StandardError => e
          results << e
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    threads.each(&:join)
    values = 2.times.map { results.pop }
    assert_equal 1, values.count(1)
    assert_equal 1, values.count { |value| value.is_a?(ActiveRecord::RecordNotSaved) }
    assert_equal 1, ProductAdjustment.where(product_id: @product_id, status: "pending").count
  end

  test "concurrent Mollie callbacks create exactly one original state" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order = participant.order
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Ticket")
    @created_audit_items = { "Participant" => participant.id, "Order" => order.id,
      "Product" => order.products.pluck(:id), "Payment" => payment.id }
    remote = OpenStruct.new(status: "paid", amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "EUR"))
    ready = Queue.new
    start = Queue.new
    errors = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          Payment.find(payment.id).sync_from_mollie!(remote)
        rescue StandardError => e
          errors << e
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    threads.each(&:join)
    assert errors.empty?, errors.size.to_s
    assert payment.reload.paid?
    assert_equal 1, order.products.first.product_adjustments.where(sequence: 0).count
  end
end
