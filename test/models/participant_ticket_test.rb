require "test_helper"

# == Schema Information
#
# Table name: participant_tickets
#
#  id                         :bigint           not null, primary key
#  attendance_option_override :string
#  friends_prompt_pending     :boolean          default(FALSE), not null
#  invalidated_at             :datetime
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  participant_id             :bigint           not null
#
# Indexes
#
#  index_participant_tickets_on_participant_id  (participant_id)
#
# Foreign Keys
#
#  fk_rails_...  (participant_id => participants.id)
#
class ParticipantTicketTest < ActiveSupport::TestCase
  test "a new ticket uses the participant's attendance, age and pricing tier" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.age_group = "0-11"
    participant.attendance_option = "weekend_only"

    travel_to Time.zone.local(2026, 8, 1) do
      participant.save!
    end

    assert_equal 1000, participant.reload.participant_ticket.price_cents
    assert_equal "weekend_only", participant.attendance_option
  end

  test "changes to attendance or age reprice an open product through the pricing service" do
    participant = participants(:three)
    participant.order.update_column(:status, "draft")
    travel_to Time.zone.local(2026, 9, 1) do
      participant.update!(age_group: "12-17", attendance_option: "weekend_only")
    end
    assert_equal 3000, participant.reload.participant_ticket.price_cents
  end

  test "changing participant details does not reprice a submitted order" do
    participant = participants(:three)
    ticket = participant.participant_ticket
    original_price = ticket.price_cents

    travel_to Time.zone.local(2026, 9, 1) do
      participant.update!(age_group: "12-17", attendance_option: "weekend_only")
    end

    assert_equal original_price, ticket.reload.price_cents
  end

  test "changing the participant does not change an already paid ticket price" do
    participant = participants(:two)
    ticket = participant.participant_ticket
    original_price = ticket.price_cents
    participant.update!(age_group: "0-11", attendance_option: "all_events")
    assert_equal original_price, ticket.reload.price_cents
    assert_equal 5000, payments(:paid_payment).reload.amount_cents
  end

  test "payment status does not establish or clear the product price" do
    participant = participants(:three)
    product = participant.order.products.sole
    original_price = product.price_cents
    payment = participant.order.payments.create!(amount_cents: original_price, description: "Payment", status: "pending")
    payment.update!(status: "paid")
    assert_equal original_price, product.reload.price_cents
  end

  test "a participant can retain an invalidated paid ticket and start a new draft ticket" do
    participant = participants(:two)
    old_ticket = participant.participant_ticket
    assert old_ticket.valid_admission?
    old_ticket.invalidate_admission!
    assert_not old_ticket.valid_admission?
    assert participant.can_purchase_ticket?

    new_ticket = participant.add_ticket_to_draft_order!
    assert_not_equal old_ticket, new_ticket
    assert_equal 2, participant.participant_tickets.count
    assert new_ticket.order.draft?
  end

  test "partial refund does not invalidate a paid admission" do
    ticket = participants(:two).participant_ticket
    payment = ticket.payments.completed.first
    payment.update_column(:amount_refunded_cents, 500)

    assert ticket.reload.valid_admission?
    assert_not ticket.participant.can_purchase_ticket?
  end

  test "full refund invalidates admission and replacement payment restores automatic status" do
    participant = participants(:two)
    ticket = participant.participant_tickets.sole
    order = ticket.order
    payment = payments(:paid_payment)
    original = [ticket.id, ticket.product.id, order.id, payment.id]

    payment.update!(amount_refunded_cents: 2_500)
    assert ticket.reload.valid_admission?
    assert_equal "paid", participant.reload.status
    payment.update!(amount_refunded_cents: order.total_cents)
    assert order.reload.fully_refunded?
    assert order.closed?
    assert_not order.cancellable?
    assert_equal "paid", payment.reload.status
    assert_not ticket.reload.valid_admission?
    assert_equal "canceled", participant.reload.status
    assert_nil participant.admin_status
    assert participant.can_purchase_ticket?

    replacement = participant.add_ticket_to_draft_order!
    assert_equal replacement.price_for, replacement.product.price_cents
    assert_equal "email_confirmed", participant.reload.status
    replacement.order.update_column(:status, "submitted")
    replacement.order.payments.create!(amount_cents: replacement.order.total_cents, description: "Replacement", status: "paid")
    assert_equal "paid", participant.reload.status
    assert_not participant.can_purchase_ticket?
    assert_equal original, [ticket.reload.id, ticket.product.id, ticket.order.id, payment.reload.id]
  end

  test "admin cancellation does not affect validity or purchase eligibility" do
    participant = participants(:two)
    ticket = participant.participant_tickets.sole
    participant.update!(admin_status: "canceled")
    assert ticket.valid_admission?
    assert_not participant.can_purchase_ticket?
    payments(:paid_payment).update!(amount_refunded_cents: ticket.order.total_cents)
    assert participant.reload.can_purchase_ticket?
    replacement = participant.add_ticket_to_draft_order!
    replacement.order.update_column(:status, "submitted")
    replacement.order.payments.create!(amount_cents: replacement.order.total_cents, description: "Replacement", status: "paid")
    assert_equal "canceled", participant.reload.status
    assert replacement.reload.valid_admission?
    assert_not participant.can_purchase_ticket?
    participant.update!(admin_status: nil)
    assert_equal "paid", participant.reload.status
  end

  test "only a successful full refund of a positive order invalidates admission" do
    ticket = participants(:two).participant_tickets.sole
    order = ticket.order
    payment = payments(:paid_payment)
    payment.update!(amount_charged_back_cents: order.total_cents)
    assert_not ticket.reload.valid_admission?
    assert_equal "canceled", ticket.participant.reload.status
    payment.update!(amount_refunded_cents: order.total_cents - 1)
    assert_not order.reload.fully_refunded?
    assert_not ticket.reload.valid_admission?
    payment.update_column(:status, "failed")
    payment.update_column(:amount_refunded_cents, order.total_cents)
    assert_not order.reload.fully_refunded?
    payment.update_column(:status, "paid")
    ticket.product.update_column(:price_cents, 0)
    payment.update_column(:amount_refunded_cents, 0)
    assert_not order.reload.fully_refunded?
  end

  test "a mixed order invalidates every ticket only when the entire order is refunded" do
    ticket = participant_tickets(:two)
    other_ticket = participant_tickets(:three)
    order = ticket.order
    other_ticket.product.update_column(:order_id, order.id)
    booking = users(:two).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26), single_rooms: 1)
    booking.product.update_column(:order_id, order.id)
    payment = payments(:paid_payment)
    payment.update_column(:amount_cents, order.total_cents)
    payment.update!(amount_refunded_cents: ticket.product.price_cents)
    assert ticket.reload.valid_admission?
    assert other_ticket.reload.valid_admission?
    payment.update!(amount_refunded_cents: order.total_cents)
    assert_not ticket.reload.valid_admission?
    assert_not other_ticket.reload.valid_admission?
    assert_equal "canceled", ticket.participant.reload.status
    assert_equal "canceled", other_ticket.participant.reload.status
    assert_equal booking, booking.reload.product.productable
    assert_equal order, booking.order
  end

  %w[failed canceled expired].each do |terminal_status|
    test "an in-progress payment blocks another ticket while a #{terminal_status} attempt releases it" do
      participant = participants(:three)
      payment = participant.order.payments.create!(amount_cents: participant.order.total_cents, description: "Attempt", status: "pending")
      assert_not participant.can_purchase_ticket?

      payment.update!(status: terminal_status)
      assert participant.reload.can_purchase_ticket?
    end
  end

  test "visitors may exist without any ticket" do
    visitor = participants(:visitor_one)
    assert_empty visitor.participant_tickets
    assert_not visitor.can_purchase_ticket?
  end
end
