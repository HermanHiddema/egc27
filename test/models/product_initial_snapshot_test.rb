require "test_helper"
require "ostruct"

class ProductInitialSnapshotTest < ActiveSupport::TestCase
  setup do
    @previous_friends_enabled = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @participant = participants(:three).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.order
  end

  teardown do
    ENV["FRIENDS_ENABLED"] = @previous_friends_enabled
  end

  test "manual payment snapshots every product and preserves original details" do
    booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 26), single_rooms: 1, breakfasts: 1)
    donation = Donation.create!(participant: @participant, show_in_sponsor_list: true)
    @order.products.create!(productable: donation, price_cents: 2_500)
    membership = FriendMembership.create!(participant: @participant, tier: "bronze", show_badge: true, show_in_sponsor_list: true)
    @order.products.create!(productable: membership)
    assert_empty ProductAdjustment.where(product_id: @order.products.select(:id))

    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Cash", status: "paid",
      provider: "manual", payment_method: "cash", payment_date: Date.current)
    snapshots = @order.products.includes(:product_adjustments).to_h { |product| [product.productable_type, product.product_adjustments.sole.new_state] }
    assert_equal %w[Donation FriendMembership HostelBooking ParticipantTicket], snapshots.keys.sort
    snapshots.each_value { |state| assert_empty state.keys & %w[product_id order_id original_state] }
    assert_equal payment.id, snapshots.fetch("Donation").dig("payment", "id")
    assert_equal true, snapshots.fetch("Donation").dig("product_properties", "show_in_sponsor_list")
    assert_equal true, snapshots.fetch("FriendMembership").dig("product_properties", "show_badge")
    assert_equal membership.benefits_version, snapshots.fetch("FriendMembership").dig("product_properties", "benefits_version")
    assert_equal booking.single_room_price_cents, snapshots.fetch("HostelBooking").dig("pricing_basis", "room_prices_cents", "single_rooms")
    assert_equal @participant.id, snapshots.fetch("ParticipantTicket").dig("product_properties", "participant_id")
    donation.update!(show_in_sponsor_list: false)
    payment.update!(reference: "Changed later")
    assert_equal true, donation.product.product_adjustments.sole.new_state.dig("product_properties", "show_in_sponsor_list")
    assert_nil donation.product.product_adjustments.sole.new_state.dig("payment", "reference")
  end

  test "mollie success is idempotent and preserves the price before a deadline" do
    travel_to Time.zone.local(2027, 1, 31, 12) do
      OrderRepricingService.call(order: @order, date: Date.current)
      @payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Ticket")
    end
    travel_to Time.zone.local(2027, 2, 1, 12) do
      remote = OpenStruct.new(status: "paid", amount: OpenStruct.new(value: format("%.2f", @payment.amount_cents / 100.0), currency: "EUR"))
      2.times { @payment.sync_from_mollie!(remote) }
    end
    initial = @order.products.first.product_adjustments.sole
    assert_equal 0, initial.sequence
    assert_equal "early", initial.new_state.dig("pricing_basis", "period")
    assert_equal 22000, initial.new_state.dig("pricing_basis", "ticket_prices_cents", "all_events")
  end

  test "a legacy payment without evidence requires reconciliation" do
    payment = payments(:open_payment)
    payment.update_column(:purchase_context, nil)
    remote = OpenStruct.new(status: "paid")
    payment.sync_from_mollie!(remote)
    assert payment.reload.reconciliation_required?
    assert_equal "open", payment.status
    assert_empty payment.order.products.first.product_adjustments
  end

  test "an in-flight payment with old purchase context finalizes in the new format" do
    payment = payments(:open_payment)
    product = payment.order.products.sole
    context = payment.purchase_context
    state = context.fetch(product.id.to_s)
    state["original_state"] = state.delete("product_properties")
    state["order_id"] = product.order_id
    state["product_id"] = product.id
    payment.update_column(:purchase_context, context)

    payment.sync_from_mollie!(OpenStruct.new(status: "paid"))

    assert payment.reload.paid?
    snapshot = product.product_adjustments.sole.new_state
    assert_equal state["original_state"], snapshot["product_properties"]
    assert_empty snapshot.keys & %w[product_id order_id original_state]
  end
end
