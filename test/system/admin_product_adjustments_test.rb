require "application_system_test_case"
require_relative "../support/product_adjustment_records"

class AdminProductAdjustmentsTest < ApplicationSystemTestCase
  include Warden::Test::Helpers
  include ProductAdjustmentRecords

  setup do
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Warden.test_mode!
    login_as users(:admin), scope: :user
    @product = products(:four)
    capture_initial_state(@product)
  end

  teardown do
    Rails.cache = @original_cache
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
    assert_selector "[data-expected-refund]", text: Settlement.format_cents(3000)
    assert_nil @product.productable.reload.attendance_option_override
    click_button "Edit proposal"
    assert_selector "#adjustment_attendance_option option:checked", text: "Week 1 + Weekend"
    assert_field "Effective date", with: "15/03/2027"
    click_button "Preview change"
    find_button("Confirm change").send_keys(:enter)

    assert_text "Adjustment 1 applied."
    assert_equal "first_week_plus_weekend", @product.productable.reload.attendance_option
  end

  test "a narrow cancellation preview can be exited or confirmed with Back working without Turbo" do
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
    assert_button "Confirm cancellation"
    page.refresh
    find_button("Confirm cancellation").evaluate_script("this.form.dataset.turbo = 'false'")
    click_button "Confirm cancellation"
    assert_text "Product canceled"
    assert @product.reload.canceled?

    page.go_back
    assert_current_path admin_order_path(@product.order)
    assert_text "Item was canceled on"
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

  test "browser Back after confirming a cancellation returns to the Order" do
    order_path = admin_order_path(@product.order, sort: "order_id", direction: "desc", status: ["paid"])
    visit order_path
    click_link "Cancel Product"
    fill_in "Effective date", with: "15/03/2027"
    click_button "Preview cancellation"
    click_button "Confirm cancellation"
    assert_text "Adjustment 1 applied."

    page.go_back
    assert_current_path order_path
    assert_text "Item was canceled on"
  end

  test "a preview restored from the browser cache reloads" do
    visit admin_order_path(@product.order)
    click_link "Cancel Product"
    fill_in "Effective date", with: "15/03/2027"
    click_button "Preview cancellation"
    assert_button "Confirm cancellation"

    page.execute_script(<<~JS)
      document.querySelector("[data-adjustment-preview]").id = "restored-preview";
      window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: false }));
    JS
    assert_selector "#restored-preview"

    page.execute_script('window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))')
    assert_no_selector "#restored-preview"
    assert_button "Confirm cancellation"
  end

  test "the hostel downgrade combines new dates and fewer breakfasts while keeping rooms read-only" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 8, 1),
      single_rooms: 1, double_rooms: 1, breakfasts: 1)
    pay_adjustment_order(booking.order)
    visit admin_hostel_booking_path(booking)
    click_link "Change Product"

    assert_no_selector "button[data-quantity-step='up']", visible: :all
    assert_no_field "2-person room"
    assert_no_field "1-person room"
    assert_text "1 × 1-person room · 1 × 2-person room"
    assert_equal "textfield", find_field("Breakfasts per night").evaluate_script("getComputedStyle(this).appearance")
    fill_in "Departure date", with: "31/07/2027"
    find("button[aria-label='Decrease breakfasts']").send_keys(:enter)
    assert_field "Breakfasts per night", with: "0"

    click_button "Preview change"
    assert_text "0 breakfasts per night"
    assert_text "24 Jul - 01 Aug 2027 (8 nights)"
    assert_text "24 Jul - 31 Jul 2027 (7 nights)"
    assert_equal 8, booking.reload.nights
    click_button "Confirm change"
    assert_text "Adjustment 1 applied."
    assert_equal 7, booking.reload.nights
    assert_equal 0, booking.breakfasts
    assert_equal 1, booking.reload.double_rooms
    assert_equal 1, booking.single_rooms
  end

  test "regular hostel booking quantity buttons still update the price preview" do
    visit new_hostel_booking_path
    find("button[aria-label='Increase 1-person room']").click
    assert_text "1 × 1-person room"
    find("button[aria-label='Decrease 1-person room']").click
    assert_text "Choose rooms or beds to see the price calculation."
  end
end
