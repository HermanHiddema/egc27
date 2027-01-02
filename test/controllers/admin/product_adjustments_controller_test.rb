require "test_helper"
require_relative "../../support/product_adjustment_records"

class Admin::ProductAdjustmentsControllerTest < ActionDispatch::IntegrationTest
  include ProductAdjustmentRecords

  setup do
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @product = products(:four)
    @order = @product.order
    capture_initial_state(@product)
    @admin = users(:admin)
    sign_in @admin
  end

  teardown do
    Rails.cache = @original_cache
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
    assert_select "[data-expected-refund]", text: Settlement.format_cents(3000)
    assert_select "p", text: /ticket will remain valid for the reduced attendance/

    assert_difference "ProductAdjustment.count", 1 do
      post apply_path("change"), params: { preview_reference: token, refund_cents: 90_000, price_cents: 1 }
    end
    assert_redirected_to admin_order_path(@order, anchor: "product-#{@product.id}")
    follow_redirect!
    assert_select "p", text: /Week 1 \+ Weekend/
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted on 15/03/2027"
    assert_select "dd", text: Settlement.format_cents(3000)
    assert_select "dd", text: Settlement.format_cents(0)
    assert_equal 19_000, @order.reload.total_cents
    assert_equal 0, payments(:manual_payment).reload.amount_refunded_cents

    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "abandoned", admin: @admin,
      effective_date: Date.new(2027, 3, 16), refund_cents: 500)
    get admin_participant_ticket_path(@product.productable)
    assert_response :success
    assert_select "p", text: "Original purchase price: € 190.00" do
      assert_select "+ p", text: "Expected refunds from adjustments: € 30.00"
    end
    assert_select "li", text: /Initial state.*All events/
    assert_select "li", text: /Adjustment 1.*Shorter visit/m
    assert_select "p", text: /Expected refund.*30/

    assert_no_difference "ProductAdjustment.count" do
      post apply_path("change"), params: { preview_reference: token }
    end
    assert_response :unprocessable_entity
    assert_match(/preview is no longer current/, response.body)
  end

  test "Admin Order dates the first applied change and omits the date after another change" do
    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "abandoned", admin: @admin,
      effective_date: Date.new(2027, 3, 10))
    token = preview("change", attendance_option: "first_week_plus_weekend")
    post apply_path("change"), params: { preview_reference: token }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted on 15/03/2027"

    token = preview("change", attendance_option: "weekend_only", effective_date: "25/03/2027")
    post apply_path("change"), params: { preview_reference: token }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Ticket was adjusted"

    travel_to Time.zone.local(2027, 4, 10, 12, 30) do
      token = preview("cancellation", effective_date: "26/03/2027")
      post apply_path("cancellation"), params: { preview_reference: token }
    end
    follow_redirect!
    assert_select "#product-#{@product.id} .text-red-700", text: "Item was canceled on 10/04/2027"
    assert_select "#product-#{@product.id} .text-amber-800", text: /was adjusted/, count: 0
  end

  test "change and cancellation previews reject dates before the previous applied adjustment" do
    token = preview("change", attendance_option: "first_week_plus_weekend")
    post apply_path("change"), params: { preview_reference: token }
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
    assert_select "[data-expected-refund]", text: Settlement.format_cents(0)
    assert_no_difference "Refund.count" do
      post apply_path("cancellation", origin: "product"), params: { preview_reference: token }
    end
    assert_redirected_to admin_participant_ticket_path(@product.productable)
    follow_redirect!
    assert_select "p", text: /Product canceled/
    assert_select "a", text: "Cancel Product", count: 0
    assert_select "a", text: "Change Product", count: 0
    assert_select "strong", text: "Not valid"
    assert_select "strong", text: "Expected refunds from adjustments:", count: 0
  end

  test "Friends detail pages show each Product refund above its Order and membership history last" do
    with_friends_enabled do
      participant = participants(:four)
      user = participant.user
      order = user.draft_order!
      donation = FriendsPurchaseService.add_donation!(order:, participant:, amount_cents: 5000,
        actor: user, show_in_sponsor_list: true)
      membership = FriendsPurchaseService.add_membership!(order:, participant:, tier: "bronze",
        actor: user, show_in_sponsor_list: true, show_badge: true)
      pay_adjustment_order(order)

      filters = { sort: "total", direction: "desc", status: ["paid"] }
      navigation = filters.merge(from_order: "1")
      donation_path = admin_donation_path(donation.productable, **navigation)
      membership_path = admin_friend_membership_path(membership.productable, **navigation)
      get admin_order_path(order, **filters)
      assert_select "a[href=?]", donation_path, text: "Donation ##{donation.productable_id}"
      assert_select "a[href=?]", membership_path, text: "Bronze Friends membership"

      { donation_path => donation, membership_path => membership }.each do |path, product|
        get path
        assert_response :success
        assert_select "a[href=?]", admin_order_path(order, anchor: "product-#{product.id}", **filters), text: "Back to Order"
        assert_select "strong", text: "Expected refunds from adjustments:", count: 0

        workflow = ProductAdjustmentWorkflow.new(product:, admin: @admin)
        preview = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 3, 15))
        workflow.apply!(workflow.confirmation_for(preview))

        get path
        assert_response :success
        assert_select "p", text: "Expected refunds from adjustments: #{Settlement.format_cents(product.price_cents / 2)}" do
          assert_select "+ p", text: "Order: Order ##{order.id}"
        end
      end

      assert_equal ["Correct recognition preferences", "Product adjustment history"], css_select("#benefits ~ section > h2").map(&:text)
      assert_select ".container-wide > section:last-child > h2", text: "Product adjustment history"

      recognition_path = friend_membership_recognition_admin_participant_path(participant, membership_id: membership.productable_id, **navigation)
      assert_select "form[action=?]", recognition_path
      patch recognition_path, params: { friend_membership: { show_badge: "0" } }
      assert_redirected_to membership_path
    end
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
      get preview_path("cancellation")
      assert_redirected_to root_path
      post apply_path("cancellation"), params: { preview_reference: "invalid" }
      assert_redirected_to root_path
      sign_out user
    end
    assert_equal 1, @product.product_adjustments.count
  end

  test "direct, cross-action, changed, and expired confirmations do not modify an entitlement" do
    filters = { sort: "order_id", status: ["paid"] }
    destination = admin_order_path(@order, anchor: "product-#{@product.id}", **filters)
    token = preview("cancellation", **filters)
    assert_no_difference "ProductAdjustment.count" do
      post apply_path("cancellation"), params: { refund_cents: 50_000 }
      assert_response :unprocessable_entity
      post apply_path("change", **filters), params: { preview_reference: token }
      assert_redirected_to destination, status: :see_other
      post apply_path("cancellation", **filters), params: { preview_reference: token.reverse }
      assert_redirected_to destination, status: :see_other
      travel 31.minutes do
        get preview_path("cancellation", preview_reference: token, **filters)
        assert_redirected_to destination
        assert_equal "This preview has expired. Start the adjustment again.", flash[:alert]
        post apply_path("cancellation", **filters), params: { preview_reference: token }
        assert_redirected_to destination, status: :see_other
        assert_equal "This preview has expired. Start the adjustment again.", flash[:alert]
      end
    end
    assert_nil @product.reload.canceled_at
  end

  test "the GET preview is refreshable and returns to the Order after confirmation" do
    filters = { sort: "order_id", status: ["paid"] }
    destination = admin_order_path(@order, anchor: "product-#{@product.id}", **filters)
    get preview_path("cancellation", **filters)
    assert_redirected_to destination

    reference = preview("cancellation", **filters)
    path = preview_path("cancellation", preview_reference: reference, **filters)

    payments(:manual_payment).update_columns(amount_charged_back_cents: 3000, reconciliation_required: true)
    get path
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_select "button", text: "Confirm cancellation"
    assert_select "[data-expected-refund]", text: Settlement.format_cents(9500)
    head path
    assert_response :success
    assert_empty response.body

    post apply_path("cancellation", **filters), params: { preview_reference: reference }
    assert_redirected_to destination

    assert_no_difference "ProductAdjustment.count" do
      get path
      assert_redirected_to destination
      assert_nil flash[:alert]
      head path
      assert_redirected_to destination
      assert_empty response.body
      Rails.cache.clear
      get path
      assert_redirected_to destination
      assert_nil flash[:alert]
    end
  end

  test "a preview reference belongs to the admin who created it" do
    reference = preview("cancellation")
    other_admin = users(:editor)
    other_admin.update!(role: "admin")
    sign_out @admin
    sign_in other_admin

    get preview_path("cancellation", preview_reference: reference)
    assert_redirected_to admin_order_path(@order, anchor: "product-#{@product.id}")
    assert_no_difference "ProductAdjustment.count" do
      post apply_path("cancellation"), params: { preview_reference: reference }
      assert_redirected_to admin_order_path(@order, anchor: "product-#{@product.id}"), status: :see_other
    end
  end

  test "an evicted hostel adjustment preview returns to the booking and preserves its filters" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
    pay_adjustment_order(booking.order)
    @product = booking.product
    @order = booking.order
    filters = { booking_status: "active", payment_status: ["paid"], direction: "asc", sort: "arrival", page: "2" }
    navigation = filters.merge(origin: "product")
    reference = preview("change", departure_date: "26/07/2027", **navigation)
    Rails.cache.clear

    assert_no_difference "ProductAdjustment.count" do
      get preview_path("change", preview_reference: reference, **navigation)
      assert_redirected_to admin_hostel_booking_path(booking, **filters)
      follow_redirect!
      assert_select "[role='alert']", text: "This Product change preview is no longer available. Check the Product’s current state before starting another change."
      assert_select "a[href=?]", admin_hostel_bookings_path(**filters), text: /Back to hostel bookings/
      assert_select "a", text: "Change Product"

      post apply_path("change", **navigation), params: { preview_reference: reference }
      assert_redirected_to admin_hostel_booking_path(booking, **filters), status: :see_other
      assert_equal "This Product change preview is no longer available. Check the Product’s current state before starting another change.", flash[:alert]
    end
    assert_equal Date.new(2027, 7, 27), booking.reload.departure_date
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
    assert_select "dt", text: "Expected refunds from adjustments", count: 0
    get new_path("change", **filters)
    assert_response :success
    assert_select "p", text: /Current entitlement:.*1 × 2-person room/
    assert_select "input[name='adjustment[arrival_date]'][value='25/07/2027']"
    assert_select "input[name='adjustment[breakfasts]']"
    HostelBooking::ROOM_TYPES.each { |field| assert_select "input[name='adjustment[#{field}]']", count: 0 }
    assert_select "button[data-quantity-step='down']", count: 1
    assert_select "button[data-quantity-step='up']", count: 0

    reference = preview("change", departure_date: "26/07/2027")
    assert_select "h2.text-sm", text: "Current entitlement"
    assert_select "h2.text-sm", text: "Proposed entitlement"
    assert_select "h2 + p", text: "25 Jul - 27 Jul 2027 (2 nights)"
    assert_select "h2 + p", text: "25 Jul - 26 Jul 2027 (1 night)"
    assert_select "h2 + p + p", text: "1 × 2-person room · 0 breakfasts per night", count: 2
    assert_select "h2 + p + p + p.text-sm.text-neutral-700", text: /\AReference value/, count: 2
    post apply_path("change"), params: { preview_reference: reference }
    follow_redirect!
    assert_select "#product-#{@product.id} .text-amber-800", text: "Booking was adjusted on 15/03/2027"

    token = preview("cancellation", **filters)
    assert_select "h2 + p", text: "25 Jul - 26 Jul 2027 (1 night)"
    assert_select "h2 + p", text: "Canceled"
    assert_select "h2 + p + p.text-sm.text-neutral-700", text: "Reference value € 0.00"
    post apply_path("cancellation", **filters), params: { preview_reference: token }
    assert_redirected_to admin_hostel_booking_path(booking, **filters.except(:origin))
    follow_redirect!
    assert_select "dd", text: "Booking canceled"
    assert_select "h2:contains('Booking details') ~ p", text: "25 Jul - 26 Jul 2027 · 1 night · 2 beds"
    assert_select "li:has(p:contains('Initial state')) p", text: /\A25 Jul - 27 Jul 2027 \(2 nights\)/
    assert_select "li:has(p:contains('Adjustment 1'))" do
      assert_select "p", text: /\APrevious: 25 Jul - 27 Jul 2027 \(2 nights\)/
      assert_select "p", text: /\ANew: 25 Jul - 26 Jul 2027 \(1 night\)/
    end
    assert_select "dt", text: "Expected refunds from adjustments" do
      assert_select "+ dd", text: Settlement.format_cents(@product.price_cents / 2)
    end
    get admin_hostel_bookings_path, params: { booking_status: "active" }
    assert_select "td a", text: "##{booking.id}", count: 0
    get admin_hostel_bookings_path, params: { booking_status: "canceled" }
    assert_select "td a", text: "##{booking.id}"
    assert_select "td", text: /Paid/
  end

  test "hostel details omit the refund total when an applied cancellation has no refund" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 26), double_rooms: 1)
    pay_adjustment_order(booking.order)
    @product = booking.product
    @order = booking.order

    token = preview("cancellation", origin: "product", effective_date: "01/07/2027")
    post apply_path("cancellation", origin: "product"), params: { preview_reference: token }
    assert_redirected_to admin_hostel_booking_path(booking)
    follow_redirect!
    assert_select "dd", text: "Booking canceled"
    assert_select "dt", text: "Expected refunds from adjustments", count: 0
  end

  test "hostel room changes are rejected on preview and confirmation" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 28), double_rooms: 2)
    pay_adjustment_order(booking.order)
    @product = booking.product
    @order = booking.order
    booking_before = booking.reload.attributes

    assert_no_difference "ProductAdjustment.count" do
      [{ double_rooms: 1 }, { double_rooms: 0, single_rooms: 2 }].each do |rooms|
        post preview_path("change"), params: { adjustment: rooms.merge(departure_date: "27/07/2027", effective_date: "15/03/2027") }
        assert_response :unprocessable_entity
        assert_select "li", text: "The form contains fields that cannot be changed for this Product."
      end

      workflow = ProductAdjustmentWorkflow.new(product: @product, admin: @admin)
      preview = workflow.preview(type: "change", changes: { departure_date: "2027-07-27" }, effective_date: Date.new(2027, 3, 15))
      legacy_preview = preview.with(changes: preview.changes.merge("double_rooms" => 1))
      error = assert_raises(ProductAdjustmentWorkflow::Invalid) { workflow.apply!(workflow.confirmation_for(legacy_preview)) }
      assert_equal "Only stay dates and breakfasts can change.", error.message
    end
    assert_equal booking_before, booking.reload.attributes
  end

  test "a hostel booking with one night and no breakfasts has no downgrade action even with multiple rooms" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 26), double_rooms: 2)
    pay_adjustment_order(booking.order)
    @product = booking.product
    @order = booking.order

    get admin_hostel_booking_path(booking)
    assert_response :success
    assert_select "a", text: "Change Product", count: 0
    assert_select "a", text: "Cancel Product"
    get new_path("change", origin: "product")
    assert_redirected_to admin_hostel_booking_path(booking)
    assert_equal "No further downgrade is available for this Product.", flash[:alert]
  end

  private

  def preview(type, effective_date: "15/03/2027", origin: nil, attendance_option: nil, reason: nil, departure_date: nil, **filters)
    post preview_path(type, origin:, **filters), params: { adjustment: { effective_date:, attendance_option:, reason:, departure_date: }.compact }
    assert_response :see_other
    follow_redirect!
    assert_response :success
    css_select("input[name='preview_reference']").sole["value"]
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
