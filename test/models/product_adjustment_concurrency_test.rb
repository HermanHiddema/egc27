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

  test "confirmation sees the refund committed by a concurrent payment writer" do
    product = Product.find(@product_id)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    token = workflow.confirmation_for(workflow.preview(type: "cancellation", effective_date: Date.new(2027, 3, 15)))
    payment_started = Queue.new
    allow_payment_commit = Queue.new
    errors = Queue.new
    @created_audit_items = { "Payment" => payments(:paid_payment).id }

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
    rescue ProductAdjustmentWorkflow::Invalid => error
      errors << error
    end
    allow_payment_commit << true
    [writer, confirmation].each(&:value)
    assert_match(/preview is no longer current/, errors.pop(true).message)
    assert_equal 1, product.product_adjustments.count
    assert_not product.reload.canceled?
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
