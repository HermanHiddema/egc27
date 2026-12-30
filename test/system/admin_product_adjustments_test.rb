require "application_system_test_case"
require_relative "../support/product_adjustment_records"

class AdminProductAdjustmentsTest < ApplicationSystemTestCase
  include Warden::Test::Helpers
  include ProductAdjustmentRecords

  setup do
    Warden.test_mode!
    login_as users(:admin), scope: :user
    @product = products(:four)
    capture_initial_state(@product)
  end

  teardown do
    page.current_window.resize_to(*@original_size) if @original_size
    Warden.test_reset!
  end

  test "desktop change previews side by side and saves only after confirmation" do
    @original_size = page.current_window.size
    page.current_window.resize_to(1400, 1000)
    visit admin_order_path(@product.order)
    click_link "Change Product"
    select "Week 1 + Weekend", from: "Reduced attendance period"
    fill_in "Effective date", with: "15/03/2027"
    click_button "Preview change"

    assert_text "Current entitlement"
    assert_text "Proposed entitlement"
    assert_text "Original-rate price difference"
    assert_selector "[data-refund-due]", text: Settlement.format_cents(3000)
    assert_nil @product.productable.reload.attendance_option_override
    click_button "Edit proposal"
    assert_selector "#adjustment_attendance_option option:checked", text: "Week 1 + Weekend"
    assert_field "Effective date", with: "15/03/2027"
    click_button "Preview change"
    find_button("Confirm change").send_keys(:enter)

    assert_text "Adjustment 1 applied."
    assert_equal "first_week_plus_weekend", @product.productable.reload.attendance_option
  end

  test "narrow preview can be exited or explicitly confirmed at zero refund" do
    @original_size = page.current_window.size
    page.current_window.resize_to(390, 844)
    ticket_path = admin_participant_ticket_path(@product.productable)
    visit ticket_path
    click_link "Cancel Product"
    fill_in "Effective date", with: "01/07/2027"
    click_button "Preview cancellation"
    assert_text "The ticket will become invalid immediately."
    click_link "Cancel", exact: true
    assert_current_path ticket_path
    assert_nil @product.reload.canceled_at

    click_link "Cancel Product"
    fill_in "Effective date", with: "01/07/2027"
    click_button "Preview cancellation"
    click_button "Confirm cancellation"
    assert_text "Product canceled"
    assert @product.reload.canceled?
  end

  test "cancel-only actions align in a mixed Order on desktop and mobile" do
    @original_size = page.current_window.size
    with_friends_enabled do
      participant = participants(:four)
      order = participant.user.draft_order!
      donation = FriendsPurchaseService.add_donation!(order:, participant:, amount_cents: 123_400, actor: participant.user)
      membership = FriendsPurchaseService.add_membership!(order:, participant:, tier: "bronze", actor: participant.user)
      pay_adjustment_order(order)
      visit admin_order_path(order)

      [[1400, 1000], [390, 844]].each do |width, height|
        page.current_window.resize_to(width, height)
        endpoints = [donation, membership].map do |product|
          within "#product-#{product.id}" do
            assert_no_link "Change Product"
            find_link("Cancel Product").evaluate_script("this.getBoundingClientRect().right")
          end
        end
        assert_in_delta endpoints.first, endpoints.last, 1
      end
    end
  end

  test "the hostel downgrade provides decrease-only room and breakfast controls" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 27),
      single_rooms: 1, double_rooms: 1, breakfasts: 1)
    pay_adjustment_order(booking.order)
    visit admin_hostel_booking_path(booking)
    click_link "Change Product"

    assert_no_selector "button[data-quantity-step='up']", visible: :all
    assert_equal "textfield", find_field("Breakfasts per night").evaluate_script("getComputedStyle(this).appearance")
    2.times { find("button[aria-label='Decrease 2-person room']").click }
    find("button[aria-label='Decrease breakfasts']").send_keys(:enter)
    assert_field "2-person room", with: "0"
    assert_field "Breakfasts per night", with: "0"
    assert_field "1-person room", with: "1"

    click_button "Preview change"
    assert_text "0 breakfasts per night"
    assert_equal 1, booking.reload.double_rooms
  end

  test "regular hostel booking quantity buttons still update the price preview" do
    visit new_hostel_booking_path
    find("button[aria-label='Increase 1-person room']").click
    assert_text "1 × 1-person room"
    find("button[aria-label='Decrease 1-person room']").click
    assert_text "Choose rooms or beds to see the price calculation."
  end
end
