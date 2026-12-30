require "test_helper"
require_relative "../../support/product_adjustment_records"

class Admin::ProductAdjustmentsControllerTest < ActionDispatch::IntegrationTest
  include ProductAdjustmentRecords

  setup do
    @product = products(:four)
    @order = @product.order
    capture_initial_state(@product)
    @admin = users(:admin)
    sign_in @admin
  end

  test "Admin previews a downgrade then confirms the reduced entitlement and immutable financial history" do
    get admin_order_path(@order), params: { sort: "id", direction: "desc" }
    assert_response :success
    assert_select "a", text: "Change Product"
    assert_select "a", text: "Cancel Product"
    assert_select "p", text: /Original purchase price.*190/
    assert_select "dt", text: "Actual refunds"
    assert_select "#product-#{@product.id} .text-amber-800", text: /was adjusted/, count: 0

    get new_path("change")
    assert_response :success
    assert_select "select[name='adjustment[attendance_option]'] option", text: "Weekend Only"
    assert_select "input[name='adjustment[effective_date]']"

    token = nil
    assert_no_changes -> { @product.productable.reload.attendance_option } do
      assert_no_difference "ProductAdjustment.count" do
        token = preview("change", attendance_option: "first_week_plus_weekend", reason: "Shorter visit")
      end
    end
    assert_select "h2", text: "Current entitlement"
    assert_select "h2", text: "Proposed entitlement"
    assert_select "hr + dl dt", text: "Original purchase price"
    assert_select "hr + dl dt", text: "Refund percentage"
    assert_select "[data-refund-due]", text: Settlement.format_cents(3000)
    assert_select "p", text: /ticket will remain valid for the reduced attendance/

    assert_difference "ProductAdjustment.count", 1 do
      post apply_path("change"), params: { confirmation: token, refund_cents: 90_000, price_cents: 1 }
    end
    assert_redirected_to admin_order_path(@order, anchor: "product-#{@product.id}")
    follow_redirect!
    assert_select "p", text: /Week 1 \+ Weekend/
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted on 15/03/2027"
    assert_select "dd", text: Settlement.format_cents(3000)
    assert_select "dd", text: Settlement.format_cents(0)
    assert_equal 19_000, @order.reload.total_cents
    assert_equal 0, payments(:manual_payment).reload.amount_refunded_cents

    get admin_participant_ticket_path(@product.productable)
    assert_response :success
    assert_select "li", text: /Initial state.*All events/
    assert_select "li", text: /Adjustment 1.*Shorter visit/m
    assert_select "p", text: /Refund due.*30/

    assert_no_difference "ProductAdjustment.count" do
      post apply_path("change"), params: { confirmation: token }
    end
    assert_response :unprocessable_entity
    assert_match(/preview is no longer current/, response.body)
  end

  test "Admin Order dates the first applied change and omits the date after another change" do
    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "abandoned", admin: @admin,
      effective_date: Date.new(2027, 3, 10))
    token = preview("change", attendance_option: "first_week_plus_weekend")
    post apply_path("change"), params: { confirmation: token }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted on 15/03/2027"

    token = preview("change", attendance_option: "weekend_only", effective_date: "25/03/2027")
    post apply_path("change"), params: { confirmation: token }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted"

    travel_to Time.zone.local(2027, 4, 10, 12, 30) do
      token = preview("cancellation", effective_date: "26/03/2027")
      post apply_path("cancellation"), params: { confirmation: token }
    end
    follow_redirect!
    assert_select "#product-#{@product.id} .text-red-700", text: "Item was canceled on 10/04/2027"
    assert_select "#product-#{@product.id} .text-amber-800", text: /was adjusted/, count: 0
  end

  test "change and cancellation previews reject dates before the previous applied adjustment" do
    token = preview("change", attendance_option: "first_week_plus_weekend")
    post apply_path("change"), params: { confirmation: token }
    assert_response :see_other
    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "abandoned", admin: @admin,
      effective_date: Date.new(2027, 5, 1))

    assert_no_difference "ProductAdjustment.count" do
      { "change" => { attendance_option: "weekend_only" }, "cancellation" => {} }.each do |type, changes|
        post preview_path(type), params: { adjustment: changes.merge(effective_date: "14/03/2027") }
        assert_response :unprocessable_entity
        assert_select "li", text: "Choose an effective date on or after 15/03/2027, the effective date of the previous adjustment."
        assert_select "input[name='adjustment[effective_date]'][value='14/03/2027']"
      end
    end
    assert_not @product.reload.canceled?
    assert_equal "first_week_plus_weekend", @product.productable.reload.attendance_option

    preview("change", attendance_option: "weekend_only", effective_date: "15/03/2027")
    preview("cancellation", effective_date: "16/03/2027")
  end

  test "Superadmin cancels a Product from its detail and actual refunds stay untouched" do
    @admin.update!(role: "superadmin")
    get admin_participant_ticket_path(@product.productable)
    assert_select "a", text: "Cancel Product"
    token = preview("cancellation", origin: "product", effective_date: "01/07/2027")
    assert_select "p", text: /ticket will become invalid immediately/
    assert_select "[data-refund-due]", text: Settlement.format_cents(0)
    assert_no_difference "Refund.count" do
      post apply_path("cancellation", origin: "product"), params: { confirmation: token }
    end
    assert_redirected_to admin_participant_ticket_path(@product.productable)
    follow_redirect!
    assert_select "p", text: /Product canceled/
    assert_select "a", text: "Cancel Product", count: 0
    assert_select "a", text: "Change Product", count: 0
    assert_select "strong", text: "Not valid"
  end

  test "denied roles and mismatched Orders cannot access any adjustment endpoint" do
    get new_admin_order_product_adjustment_path(orders(:two), @product, type: "change")
    assert_response :not_found

    sign_out @admin
    [users(:editor), users(:one)].each do |user|
      sign_in user
      get new_path("cancellation")
      assert_redirected_to root_path
      post preview_path("cancellation"), params: { adjustment: { effective_date: "15/03/2027" } }
      assert_redirected_to root_path
      post apply_path("cancellation"), params: { confirmation: "invalid" }
      assert_redirected_to root_path
      sign_out user
    end
    assert_equal 1, @product.product_adjustments.count
  end

  test "direct, cross-action, changed, and expired confirmations do not modify an entitlement" do
    token = preview("cancellation")
    assert_no_difference "ProductAdjustment.count" do
      post apply_path("cancellation"), params: { refund_cents: 50_000 }
      assert_response :unprocessable_entity
      post apply_path("change"), params: { confirmation: token }
      assert_response :unprocessable_entity
      post apply_path("cancellation"), params: { confirmation: token + "edited" }
      assert_response :unprocessable_entity
      travel 31.minutes do
        post apply_path("cancellation"), params: { confirmation: token }
        assert_response :unprocessable_entity
      end
    end
    assert_nil @product.reload.canceled_at
  end

  test "invalid dates and forbidden entitlement fields are rejected on preview" do
    post preview_path("change"), params: { adjustment: { effective_date: "31/02/2027", attendance_option: "weekend_only" } }
    assert_response :unprocessable_entity
    assert_select "li", text: /must be a valid date/
    assert_select "input[name='adjustment[effective_date]'][value='31/02/2027']"
    post preview_path("change"), params: { adjustment: { effective_date: "15/03/2027", attendance_option: "weekend_only", price_cents: "1" } }
    assert_response :unprocessable_entity
    assert_match(/fields that cannot be changed/, response.body)
    assert_equal 1, @product.product_adjustments.count
  end

  test "hostel detail returns to preserved filters and active bookings exclude canceled Products" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
    pay_adjustment_order(booking.order)
    @product = booking.product
    @order = booking.order
    filters = { origin: "product", booking_status: "active", payment_status: ["paid"], direction: "asc", sort: "arrival" }
    get admin_hostel_booking_path(booking, **filters.except(:origin))
    assert_response :success
    assert_select "a", text: "Cancel Product"
    get new_path("change", **filters)
    assert_response :success
    assert_select "input[name='adjustment[arrival_date]'][value='25/07/2027']"
    assert_select "input[name='adjustment[double_rooms]']"
    assert_select "input[name='adjustment[single_rooms]']", count: 0
    assert_select "button[data-quantity-step='down']", count: 2
    assert_select "button[data-quantity-step='up']", count: 0

    post preview_path("change"), params: { adjustment: { departure_date: "26/07/2027", effective_date: "15/03/2027" } }
    assert_response :success
    post apply_path("change"), params: { confirmation: css_select("input[name='confirmation']").sole["value"] }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Booking was adjusted on 15/03/2027"

    token = preview("cancellation", **filters)
    post apply_path("cancellation", **filters), params: { confirmation: token }
    assert_redirected_to admin_hostel_booking_path(booking, **filters.except(:origin))
    follow_redirect!
    assert_select "dd", text: "Booking canceled"
    get admin_hostel_bookings_path, params: { booking_status: "active" }
    assert_select "td a", text: "##{booking.id}", count: 0
    get admin_hostel_bookings_path, params: { booking_status: "canceled" }
    assert_select "td a", text: "##{booking.id}"
    assert_select "td", text: /Paid/
  end

  private

  def preview(type, effective_date: "15/03/2027", origin: nil, attendance_option: nil, reason: nil, **filters)
    post preview_path(type, origin:, **filters), params: { adjustment: { effective_date:, attendance_option:, reason: }.compact }
    assert_response :success
    css_select("input[name='confirmation']").sole["value"]
  end

  def new_path(type, **options)
    new_admin_order_product_adjustment_path(@order, @product, type:, **options)
  end

  def preview_path(type, **options)
    preview_admin_order_product_adjustments_path(@order, @product, type:, **options)
  end

  def apply_path(type, **options)
    admin_order_product_adjustments_path(@order, @product, type:, **options)
  end
end
