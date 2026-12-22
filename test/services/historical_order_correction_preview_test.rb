require "test_helper"
require "stringio"
require "ostruct"

class HistoricalOrderCorrectionPreviewTest < ActiveSupport::TestCase
  test "preview reports candidates and skipped payment history without changes" do
    output = StringIO.new
    OrderCorrectionLock.set!(false)
    original_order = orders(:three).attributes
    original_products = orders(:three).products.map(&:attributes)

    assert_no_difference ["Order.count", "Product.count", "Payment.count", "ParticipantTicket.count"] do
      HistoricalOrderCorrectionPreview.new(output: output).call
    end

    assert_match "Candidate Order #{orders(:three).id}, User #{orders(:three).user_id}", output.string
    assert_match "Skip Order #{orders(:one).id}", output.string
    assert_match "active or unresolved payment", output.string
    assert_match "deferred: Order #{orders(:one).id}: active or unresolved payment", output.string
    assert_match "successful payment", output.string
    assert_match "Preview only", output.string
    assert_equal original_order, orders(:three).reload.attributes
    assert_equal original_products, orders(:three).products.reload.map(&:attributes)
    assert_not OrderCorrectionLock.enabled?
  end

  test "preview defers users whose draft has active payments" do
    owner = users(:one)
    booking = owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    booking.order.payments.create!(amount_cents: booking.order.total_cents, description: "Checkout", status: "open")
    output = StringIO.new

    HistoricalOrderCorrectionPreview.new(output: output).call

    assert_match "User #{owner.id}", output.string
    assert_match "draft #{booking.order.id}: deferred", output.string
  end

  test "unsuccessful Mollie payments require provider verification" do
    order = orders(:three)
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Old payment", status: "failed", mollie_payment_id: "tr_preview")
    # Historical attempts predate immutable Order snapshots.
    payment.update_column(:order_snapshot, nil)
    original = Mollie::Payment.method(:get)
    provider_status = "failed"
    Mollie::Payment.define_singleton_method(:get) { |id| OpenStruct.new(id: id, status: provider_status) }
    output = StringIO.new
    HistoricalOrderCorrectionPreview.new(output: output).call
    assert_match "Candidate Order #{order.id}", output.string

    provider_status = "pending"
    output = StringIO.new
    HistoricalOrderCorrectionPreview.new(output: output).call
    assert_match "provider reports active payment", output.string
    assert_no_match "Candidate Order #{order.id}", output.string
    assert_equal "failed", payment.reload.status
  ensure
    Mollie::Payment.define_singleton_method(:get, &original) if original
  end

  test "missing Mollie IDs are reported clearly" do
    order = orders(:three)
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Old payment", status: "failed")
    payment.update_column(:order_snapshot, nil)
    output = StringIO.new

    HistoricalOrderCorrectionPreview.new(output: output).call

    assert_match "Skip Order #{order.id}, User #{order.user_id}: ambiguous or missing Mollie ID", output.string
    runner_output = StringIO.new
    HistoricalOrderCorrectionRunner.new(output: runner_output).call
    assert_match "Skip Order #{order.id}, User #{order.user_id}: ambiguous or missing Mollie ID", runner_output.string
  end

  test "classification accepts only verified unsuccessful attempts and rejects active or ambiguous history" do
    order = orders(:three)
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Old payment", status: "failed", mollie_payment_id: "tr_old")
    payment.update_column(:order_snapshot, nil)
    original = Mollie::Payment.method(:get)
    provider_status = "failed"
    Mollie::Payment.define_singleton_method(:get) { |id| OpenStruct.new(id: id, status: provider_status) }
    classifier = HistoricalOrderCorrectionPreview.new

    %w[failed canceled expired].each do |status|
      payment.update_columns(status: status)
      provider_status = status
      assert_nil classifier.classification(order.reload), status
    end
    %w[open pending authorized].each do |status|
      payment.update_columns(status: status)
      assert_equal "active or unresolved payment", classifier.classification(order.reload)
    end
    payment.update_columns(status: "paid", amount_refunded_cents: payment.amount_cents)
    assert_equal "successful payment", classifier.classification(order.reload)
    payment.update_columns(status: "failed", provider: "manual", amount_refunded_cents: 0)
    assert_equal "ambiguous payment or reversal history", classifier.classification(order.reload)
  ensure
    Mollie::Payment.define_singleton_method(:get, &original) if original
  end
end
