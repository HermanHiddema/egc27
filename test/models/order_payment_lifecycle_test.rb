require "test_helper"
require "ostruct"

class OrderPaymentLifecycleTest < ActiveSupport::TestCase
  setup do
    @participant = participants(:three).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.order
  end

  test "unsuccessful attempts leave the basket editable and preserve earlier amounts" do
    first = @order.payments.create!(amount_cents: @order.total_cents, description: "First attempt")
    assert @order.reload.draft?
    assert_not @order.editable?
    assert_raises(ActiveRecord::RecordNotSaved) { @order.empty_basket! }
    assert_raises(ActiveRecord::RecordNotSaved) do
      @order.payments.create!(amount_cents: @order.total_cents, description: "Concurrent attempt")
    end

    first.update!(status: "failed")
    assert @order.reload.editable?
    assert_raises(ActiveRecord::RecordNotSaved) { @order.change_draft_owner!(users(:two), clear_products: true) }
    old_amount = first.amount_cents
    booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    second = @order.payments.create!(amount_cents: @order.total_cents, description: "Second attempt")
    assert_operator second.amount_cents, :>, old_amount
    assert_equal old_amount, first.reload.amount_cents
    assert_equal 1, first.order_snapshot.fetch("products").size
    assert_equal 2, second.order_snapshot.fetch("products").size
    second.update!(status: "expired")
    @order.remove_basket_product!(booking.product.id)
    assert_equal 1, @order.products.count
  end

  test "successful payment finalizes once and keeps the order closed after refund" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    payment.update!(status: "paid")
    assert @order.reload.submitted?
    assert_not @order.editable?
    assert_raises(ActiveRecord::RecordNotSaved) { @order.empty_basket! }
    payment.update!(amount_refunded_cents: 100)
    assert @order.reload.submitted?
    assert payment.reload.paid?
  end

  test "a successful payment with a changed snapshot requires reconciliation" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    @order.products.first.update_column(:price_cents, @order.total_cents + 100)
    assert_raises(ActiveRecord::RecordNotSaved) { payment.update!(status: "paid") }
    assert @order.reload.draft?
    assert_equal "open", payment.reload.status
  end

  test "manual payment finalizes the draft" do
    @order.payments.create!(amount_cents: @order.total_cents, description: "Cash", status: "paid",
      provider: "manual", payment_method: "cash", payment_date: Date.current)
    assert @order.reload.submitted?
  end

  test "late successful webhook for a changed basket locks it for reconciliation" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    payment.update!(status: "failed")
    @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    remote = OpenStruct.new(status: "paid", amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "EUR"))

    payment.sync_from_mollie!(remote)
    assert payment.reload.reconciliation_required?
    assert_equal "failed", payment.status
    assert @order.reload.draft?
    assert_not @order.editable?
    assert_equal :pending, @order.payment_action
  end

  test "successful webhook finalization is idempotent" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    remote = OpenStruct.new(status: "paid", amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "EUR"))
    payment.sync_from_mollie!(remote)
    payment.sync_from_mollie!(remote)
    assert @order.reload.submitted?
    assert payment.reload.paid?
  end

  test "a provider currency mismatch keeps the draft locked for review" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    remote = OpenStruct.new(status: "paid", amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "USD"))
    payment.sync_from_mollie!(remote)
    assert payment.reload.reconciliation_required?
    assert_equal "open", payment.status
    assert @order.reload.draft?
    assert_not @order.editable?
  end

  test "mixed product snapshots and product audit records survive a failed attempt" do
    original = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    donation = Donation.create!(participant: @participant)
    donation_product = @order.products.create!(productable: donation, price_cents: 2_500)
    membership = FriendMembership.create!(participant: @participant, tier: "bronze")
    @order.products.create!(productable: membership)
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Mixed order")
    assert_equal %w[Donation FriendMembership HostelBooking ParticipantTicket], payment.order_snapshot.fetch("products").map { |item| item.fetch("type") }.sort
    payment.update!(status: "failed")
    product_id = donation_product.id
    @order.remove_basket_product!(product_id)
    assert PaperTrail::Version.exists?(item_type: "Product", item_id: product_id, order_id: @order.id, event: "destroy")
    assert payment.reload.order_snapshot.fetch("products").any? { |item| item.fetch("id") == product_id }
  ensure
    ENV["FRIENDS_ENABLED"] = original
  end

  test "archived canceled orders grant no admission and are not outstanding" do
    @order.payments.create!(amount_cents: @order.total_cents, description: "Cash", status: "paid",
      provider: "manual", payment_method: "cash", payment_date: Date.current)
    # Ticket 3 will provide the controlled archival and restoration actions.
    @order.update_columns(status: "canceled", cancelled_at: Time.current)
    assert @order.reload.cancelled?
    assert_not @order.outstanding_payment?
    assert_not @participant.reload.valid_admission?
    assert_not @order.editable?
  end
end
