require "application_system_test_case"
require_relative "../support/product_adjustment_records"

class UserPurchaseDetailsTest < ApplicationSystemTestCase
  include Warden::Test::Helpers
  include ProductAdjustmentRecords

  setup { Warden.test_mode! }
  teardown { Warden.test_reset! }

  test "an Order owner can inspect both adjusted items on a narrow screen" do
    participant = participants(:three)
    ticket = participant.add_ticket_to_draft_order!
    booking = participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 28), single_rooms: 2, breakfasts: 2)
    pay_adjustment_order(ticket.order)
    [[ticket, { attendance_option: "weekend_only" }], [booking, { arrival_date: "2027-07-25", breakfasts: 1 }]].each do |item, changes|
      workflow = ProductAdjustmentWorkflow.new(product: item.product, admin: users(:admin))
      preview = workflow.preview(type: "change", effective_date: Date.new(2027, 3, 15), changes:)
      workflow.apply!(workflow.confirmation_for(preview))
    end
    login_as participant.user, scope: :user
    original_size = page.current_window.size
    page.current_window.resize_to(390, 844)

    visit submitted_order_path(ticket.order)
    assert_text "Ticket was adjusted on 15/03/2027"
    assert_text "Booking was adjusted on 15/03/2027"
    click_link "Participant ticket ##{ticket.id}"
    assert_text "Ticket details"
    assert_text "Original purchase"
    assert_text "Ticket was changed on 15/03/2027"
    assert_text "All events → Weekend Only"

    click_link "Back to Order"
    find_link(href: hostel_booking_path(booking)).click
    assert_text "Booking details"
    assert_text "Order and payment"
    assert_text "Original purchase"
    assert_text "Booking was changed on 15/03/2027"
    assert_text "Arrival date: 24/07/2027 → 25/07/2027"
    assert_text "2 breakfasts → 1 breakfast per night"
  ensure
    page.current_window.resize_to(*original_size) if original_size
  end
end
