require "test_helper"
require "ostruct"

class ProductAdjustmentConcurrencyTest < ActiveSupport::TestCase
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
