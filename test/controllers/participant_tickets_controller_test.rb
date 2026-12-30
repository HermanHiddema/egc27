require "test_helper"
require_relative "../support/product_adjustment_records"

class ParticipantTicketsControllerTest < ActionDispatch::IntegrationTest
  include ProductAdjustmentRecords

  test "ticket details belong to the signed-in Order owner" do
    ticket = participant_tickets(:four)
    get participant_ticket_path(ticket)
    assert_redirected_to new_user_session_path

    sign_in users(:one)
    get participant_ticket_path(ticket)
    assert_response :not_found

    sign_out users(:one)
    sign_in ticket.order.user
    get participant_ticket_path(ticket)
    assert_response :success
    assert_select "h1", "Participant ticket ##{ticket.id}"
    assert_select "a[href=?]", submitted_order_path(ticket.order), text: "Back to Order"
    assert_select "a[href=?]", participant_path(ticket.participant)
    assert_select "h2", text: "Price details"
    assert_select "h2", text: "Ticket changes", count: 0
    assert_select "dd", text: "Valid"
  end

  test "ticket details show current attendance, original purchase, and dated history" do
    product = products(:four)
    capture_initial_state(product)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    change = workflow.preview(type: "change", effective_date: Date.new(2027, 3, 15), changes: { attendance_option: "weekend_only" })
    workflow.apply!(workflow.confirmation_for(change))
    sign_in product.order.user

    get participant_ticket_path(product.productable)
    assert_response :success
    assert_select "section:has(h2:contains('Ticket details')) dd", text: "Weekend Only"
    assert_select "section:has(h2:contains('Original purchase'))" do
      assert_select "dd", text: "All events"
      assert_select "dd", text: Settlement.format_cents(product.price_cents)
    end
    assert_select "section:has(h2:contains('Ticket changes')) li", count: 1 do
      assert_select "span.font-semibold", text: "Ticket was changed on 15/03/2027"
      assert_select "span.block", text: "All events → Weekend Only"
    end

    cancellation = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 4, 10))
    workflow.apply!(workflow.confirmation_for(cancellation))
    get participant_ticket_path(product.productable)
    assert_select "section:has(h2:contains('Ticket details')) strong", text: "Ticket canceled"
    assert_select "section:has(h2:contains('Ticket changes')) li", text: "Ticket was canceled on 10/04/2027"
    assert_select "section:has(h2:contains('Order and payment')) dd", text: "Paid"
  end

  test "a historical ticket can use its purchased age group from the successful Payment snapshot" do
    ticket = participant_tickets(:four)
    payment = payments(:manual_payment)
    payment.update_columns(order_snapshot: PaymentOrderSnapshot.capture(ticket.order))
    ticket.participant.update_columns(age_group: "50+")
    sign_in ticket.order.user

    get participant_ticket_path(ticket)
    assert_response :success
    assert_select "section:has(h2:contains('Ticket details')) dd", text: "18-49"
    assert_select "section:has(h2:contains('Ticket details')) dd", text: "50+", count: 0
  end
end
