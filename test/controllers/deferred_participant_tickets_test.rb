require "test_helper"

class DeferredParticipantTicketsTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:one)
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    @order = booking.order
    @payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Hostel payment", status: "pending")
  end

  test "admin can convert a visitor while another product is being paid" do
    visitor = participants(:visitor_one)
    sign_in users(:admin)
    assert_no_difference ["ParticipantTicket.count", "Product.count", "Order.count"] do
      patch admin_participant_path(visitor), params: { participant: { participant_type: "player" } }
    end
    assert_redirected_to admin_participants_path
    assert visitor.reload.player?
    assert visitor.ticket_addition_deferred?
    assert_empty visitor.participant_tickets
    assert_match "ticket will be added", flash[:notice]

    @payment.update!(status: "failed")
    assert_equal @order, visitor.reload.draft_ticket.order
    assert_not visitor.ticket_addition_deferred?
    get edit_admin_participant_path(visitor)
    assert_equal 1, visitor.participant_tickets.count
  end

  test "deferred tickets wait for reconciliation and prefetch does not create them" do
    visitor = participants(:visitor_one)
    sign_in users(:admin)
    patch admin_participant_path(visitor), params: { participant: { participant_type: "player" } }
    assert visitor.reload.ticket_addition_deferred?

    @payment.update!(status: "failed", reconciliation_required: true)
    assert visitor.reload.ticket_addition_deferred?
    assert_empty visitor.participant_tickets

    @payment.update!(reconciliation_required: false)
    sign_out users(:admin)
    sign_in @owner
    get order_path, headers: { "Purpose" => "prefetch" }
    assert visitor.reload.ticket_addition_deferred?
    assert_empty visitor.participant_tickets

    get order_path
    assert_equal @order, visitor.reload.draft_ticket.order
    assert_not visitor.ticket_addition_deferred?
    get order_path
    assert_equal 1, visitor.participant_tickets.count
  end

  test "a user can register a player while a payment is active" do
    sign_in @owner
    assert_difference "Participant.count", 1 do
      assert_no_difference ["ParticipantTicket.count", "Product.count", "Order.count"] do
        post participants_path, params: { participant: { first_name: "New", last_name: "Player", email: @owner.email,
          participant_type: "player", age_group: "18-49", attendance_option: "weekend_only", country: "NL",
          gender: "female", club: "Club", image_use_consent: "1", accepted_terms_and_conditions: "1", accepted_privacy_policy: "1" } }
      end
    end
    participant = @owner.participants.order(:id).last
    assert_redirected_to order_path
    assert participant.ticket_addition_deferred?
    assert_empty participant.participant_tickets
    assert_equal "Registration confirmed. You will be able to pay for them once the current Order payment has completed.", flash[:notice]
    get order_path
    assert_match "Your new participant registration is saved. You will be able to pay for them once the current Order payment has completed.", response.body

    @payment.update!(status: "paid")
    assert @order.reload.submitted?
    assert_equal @owner.orders.drafts.sole, participant.reload.draft_ticket.order
    assert_not participant.ticket_addition_deferred?
    assert_equal 1, @order.products.count
  end
end
