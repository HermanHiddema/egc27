require "test_helper"
require "ostruct"

class ParticipantStatusLifecycleTest < ActiveSupport::TestCase
  setup do
    @participant = participants(:three).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.order
  end

  test "provisional ticket tracks email confirmation and survives unsuccessful or active payments" do
    assert_equal "email_confirmed", @participant.reload.status
    @participant.user.update_column(:confirmed_at, nil)
    assert_equal "unconfirmed", @participant.reload.status
    @participant.user.update_column(:confirmed_at, Time.current)
    %w[open pending authorized failed canceled expired].each do |status|
      payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: status)
      assert_equal "email_confirmed", @participant.reload.status, status
      payment.update!(status: "failed") unless payment.unsuccessful?
    end
  end

  test "removing and replacing the provisional ticket changes the status" do
    @order.remove_basket_product!(@participant.draft_ticket.product.id)
    assert_equal "canceled", @participant.reload.status
    @order.add_participant_ticket!(@participant)
    assert_equal "email_confirmed", @participant.reload.status
    @participant.update!(admin_status: "canceled")
    assert_equal "canceled", @participant.reload.status
    @participant.update!(admin_status: nil)
    assert_equal "email_confirmed", @participant.reload.status
  end

  test "full reversals remove paid admission and permit replacement tickets" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: "paid")
    assert_equal "paid", @participant.reload.status
    payment.update!(amount_charged_back_cents: payment.amount_cents - 1)
    assert_equal "paid", @participant.reload.status
    payment.update!(amount_charged_back_cents: payment.amount_cents)
    assert_equal "canceled", @participant.reload.status
    assert @participant.can_purchase_ticket?
    @participant.add_ticket_to_draft_order!
    assert_equal "email_confirmed", @participant.reload.status
  end

  test "a full refund removes admission and a replacement provisional ticket restores confirmation" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: "paid")
    payment.update!(amount_refunded_cents: payment.amount_cents)
    assert_equal "canceled", @participant.reload.status
    assert @participant.can_purchase_ticket?
    @participant.add_ticket_to_draft_order!
    assert_equal "email_confirmed", @participant.reload.status
  end

  test "legacy submitted ticket is provisional only during an active snapshot-less Mollie payment" do
    participant = participants(:one)
    payment = payments(:open_payment)
    %w[open pending authorized].each do |status|
      payment.update_columns(status: status, order_snapshot: nil)
      assert_equal "email_confirmed", participant.reload.status
    end
    participant.user.update_column(:confirmed_at, nil)
    assert_equal "unconfirmed", participant.reload.status
    participant.user.update_column(:confirmed_at, Time.current)
    payment.update_columns(status: "failed")
    assert_equal "canceled", participant.reload.status
    payment.update_columns(status: "open", order_snapshot: { "products" => [] })
    assert_equal "canceled", participant.reload.status
  end

  test "legacy active Mollie payment can succeed without re-finalizing its submitted order" do
    participant = participants(:one)
    payment = payments(:open_payment)
    order = payment.order
    old_updated_at = order.updated_at
    remote = OpenStruct.new(id: payment.mollie_payment_id, status: "paid")
    original = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |_id| remote }

    assert_equal payment, Payment.sync_from_mollie_webhook(payment.mollie_payment_id)
    assert payment.reload.paid?
    assert_not payment.reconciliation_required?
    assert_equal "paid", participant.reload.status
    assert_equal old_updated_at, order.reload.updated_at
  ensure
    Mollie::Payment.define_singleton_method(:get, &original) if original
  end

  test "canceled historical orders do not count or block a new draft ticket" do
    participant = participants(:one)
    payment = payments(:open_payment)
    payment.update_columns(status: "failed")
    order = payment.order
    order.update_columns(status: "canceled", cancelled_at: Time.current)
    ticket = participant.participant_tickets.sole
    assert_not ticket.reload.valid_admission?
    assert_not ticket.provisional?
    assert_equal "canceled", participant.reload.status
    assert participant.can_purchase_ticket?
    participant.add_ticket_to_draft_order!
    assert_equal "email_confirmed", participant.reload.status
    assert_equal order.id, ticket.reload.order.id
  end

  test "an invalidated historical ticket with an active payment does not block a replacement" do
    participant = participants(:one)
    ticket = participant.participant_tickets.sole
    ticket.update!(invalidated_at: Time.current)
    assert participant.reload.can_purchase_ticket?
    assert_equal "canceled", participant.status
    participant.add_ticket_to_draft_order!
    assert_equal "email_confirmed", participant.reload.status
  end

  test "a restored and paid historical order grants admission again" do
    participant = participants(:two)
    order = participant.order
    order.update_columns(status: "canceled", cancelled_at: Time.current)
    assert_equal "canceled", participant.reload.status
    order.update_columns(status: "submitted", cancelled_at: nil)
    assert_equal "paid", participant.reload.status
  end

  test "a partial mixed-order reversal keeps admission while a complete reversal removes it" do
    booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    assert_equal @order, booking.order
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Mixed order", status: "paid")
    payment.update!(amount_refunded_cents: payment.amount_cents / 2)
    assert_equal "paid", @participant.reload.status
    payment.update!(amount_charged_back_cents: payment.amount_cents - payment.amount_refunded_cents)
    assert_equal "canceled", @participant.reload.status
  end

  test "another valid paid ticket takes precedence over a provisional one" do
    participant = participants(:two)
    replacement = ParticipantTicket.create!(participant: participant)
    assert replacement.reload.provisional?
    assert_equal "paid", participant.reload.status
    replacement.order.remove_basket_product!(replacement.product.id)
    assert_equal "paid", participant.reload.status
  end

  test "visitor without a ticket remains confirmed" do
    assert_equal "email_confirmed", participants(:visitor_one).status
  end
end
