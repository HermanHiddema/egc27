require "test_helper"
require_relative "../support/product_adjustment_records"
require "ostruct"

class HostelBookingsControllerTest < ActionDispatch::IntegrationTest
  include ProductAdjustmentRecords
  include ActiveSupport::Testing::TimeHelpers

  def booking_params(**overrides)
    {
      hostel_booking: {
        arrival_date: "2027-07-24",
        departure_date: "2027-07-26",
        single_rooms: "1",
        double_rooms: "0",
        six_person_rooms: "0",
        mixed_dorm_beds: "2",
        female_dorm_beds: "0",
        breakfasts: "3"
      }.merge(overrides)
    }
  end

  def create_booking(user = users(:one), **attributes)
    user.hostel_bookings.create!({
      arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 26),
      double_rooms: 1
    }.merge(attributes))
  end

  def create_payment(booking, **attributes)
    booking.order.update_column(:status, "submitted") if booking.order.draft?
    booking.order.payments.create!({
      amount_cents: booking.amount_cents,
      description: booking.description
    }.merge(attributes))
  end

  def with_mollie_create_stub(mollie_payment)
    original = Mollie::Payment.method(:create)
    created_params = []
    Mollie::Payment.define_singleton_method(:create) do |**params|
      created_params << params
      mollie_payment
    end
    yield created_params
  ensure
    Mollie::Payment.define_singleton_method(:create, &original)
  end

  def with_mollie_get_stub(mollie_payment)
    original = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |_id| mollie_payment }
    yield
  ensure
    Mollie::Payment.define_singleton_method(:get, &original)
  end

  def with_mollie_simulation_enabled
    original = Rails.application.config.x.payments.simulate_mollie
    Rails.application.config.x.payments.simulate_mollie = true
    yield
  ensure
    Rails.application.config.x.payments.simulate_mollie = original
  end

  test "requires sign in to book" do
    get new_hostel_booking_path

    assert_redirected_to new_user_session_path
  end

  test "requires sign in to create a booking" do
    assert_no_difference("HostelBooking.count") do
      post hostel_bookings_path, params: booking_params
    end

    assert_redirected_to new_user_session_path
  end

  test "new shows the booking form with current prices" do
    sign_in users(:one)

    travel_to Time.zone.local(2027, 3, 1) do
      get new_hostel_booking_path
    end

    assert_response :success
    assert_select "form[data-controller='hostel-booking']"
    assert_select "select[name='hostel_booking[arrival_date]'] option", count: 15
    assert_select "select[name='hostel_booking[arrival_date]'] option[value='2027-07-24']", text: "Sat, 24/07/2027"
    assert_select "select[name='hostel_booking[departure_date]'] option[value='2027-08-08']", text: "Sun, 08/08/2027"
    assert_select "input[name='hostel_booking[female_dorm_beds]']"
    assert_select "input[name='hostel_booking[breakfasts]']"
    assert_select "button[aria-label='Increase 1-person room'][type='button']"
    assert_select "button[aria-label='Decrease 1-person room'][type='button']"
    assert_select "button[aria-label='Increase breakfasts'][type='button']"
    assert_select "button[aria-label='Decrease breakfasts'][type='button']"
    assert_match "€ 72 per night", response.body
    assert_match "These prices are valid until", response.body
  end

  test "editing a provisional booking shows quantity controls" do
    sign_in users(:one)
    booking = create_booking

    get edit_hostel_booking_path(booking)

    assert_response :success
    assert_select "button[aria-label='Increase 1-person room'][type='button']"
    assert_select "button[aria-label='Decrease breakfasts'][type='button']"
  end

  test "create saves the booking and redirects to the draft order review" do
    sign_in users(:one)

    with_mollie_create_stub(nil) do |created_params|
      travel_to Time.zone.local(2026, 12, 1) do
        assert_difference("HostelBooking.count", 1) do
          post hostel_bookings_path, params: booking_params
        end
      end

      booking = HostelBooking.last
      expected_cents = 2 * (6_900 + 2 * 2_900 + 3 * 985)
      assert_equal expected_cents, booking.amount_cents
      assert_equal Date.new(2026, 12, 1), booking.priced_on
      assert_equal users(:one), booking.user
      assert_empty booking.payments
      assert_equal "unpaid", booking.status
      assert_empty created_params
      assert_redirected_to order_path
      assert_equal "Your booking has been added. Review your order before continuing to payment.", flash[:notice]
    end

    follow_redirect!

    assert_response :success
    assert_match "Review your order", response.body
    assert_match "Total: €", response.body
  end

  test "create re-renders the form for invalid dates" do
    sign_in users(:one)

    assert_no_difference("HostelBooking.count") do
      post hostel_bookings_path, params: booking_params(arrival_date: "2027-07-23", departure_date: "2027-08-09")
    end

    assert_response :unprocessable_entity
    assert_match "can not be before 24 July 2027", response.body
    assert_match "can not be after 8 August 2027", response.body
  end

  test "editing a provisional booking updates its stored product price" do
    booking = create_booking
    old_price = booking.product.price_cents
    sign_in users(:one)

    patch hostel_booking_path(booking), params: booking_params(departure_date: "2027-07-27", single_rooms: "0", double_rooms: "1", mixed_dorm_beds: "2")

    assert_redirected_to order_path
    assert booking.reload.amount_cents > old_price
    assert_equal booking.amount_cents, booking.product.reload.price_cents
  end

  test "removing a provisional booking deletes its record and product" do
    booking = create_booking
    product = booking.product
    sign_in users(:one)

    assert_difference("HostelBooking.count", -1) do
      assert_difference("Product.count", -1) do
        delete hostel_booking_path(booking)
      end
    end

    assert_redirected_to order_path
    assert_not HostelBooking.exists?(booking.id)
    assert_not Product.exists?(product.id)
  end

  test "a user cannot edit a booking outside their account" do
    booking = create_booking(users(:two))
    sign_in users(:one)

    patch hostel_booking_path(booking), params: booking_params

    assert_response :not_found
  end

  test "index lists only the bookings of the current user" do
    own = create_booking
    other = create_booking(users(:two))
    sign_in users(:one)

    get hostel_bookings_path

    assert_response :success
    assert_select "a[href=?]", hostel_booking_path(own)
    assert_select "a[href=?]", hostel_booking_path(other), count: 0
    assert_select "td", text: own.amount_formatted
  end

  test "show is limited to the bookings of the current user" do
    other = create_booking(users(:two))
    sign_in users(:one)

    get hostel_booking_path(other)

    assert_response :not_found
  end

  test "show separates the current stay and the price details for a booking without changes" do
    booking = nil
    travel_to Time.zone.local(2026, 12, 1) do
      booking = create_booking(single_rooms: 1, double_rooms: 0, mixed_dorm_beds: 2, breakfasts: 2)
    end
    sign_in users(:one)

    get hostel_booking_path(booking)

    assert_response :success
    assert_select "h2", text: "Price details"
    assert_select "h2", text: "Original purchase", count: 0
    assert_select "h2", text: "Booking changes", count: 0
    assert_select "dt", text: "1-person room"
    assert_select "dt", text: "Breakfasts per night"
    assert_select "td", text: "1 × 1-person room × 2 nights × € 69.00"
    assert_select "td", text: "€ 138.00"
    assert_select "td", text: "2 × mixed dorm bed × 2 nights × € 29.00"
    assert_select "td", text: "€ 116.00"
    assert_select "td", text: "2 × Breakfast buffet × 2 nights × € 9.85"
    assert_select "td", text: "€ 39.40"
    assert_select "tfoot td", text: "€ 293.40"
  end

  test "show separates reduced entitlements from original purchase and dated changes" do
    booking = create_booking(single_rooms: 2, double_rooms: 0, breakfasts: 2)
    pay_adjustment_order(booking.order)
    product = booking.product
    original_price = Settlement.format_cents(product.price_cents)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    preview = workflow.preview(type: "change", effective_date: Date.new(2027, 3, 15),
      changes: { arrival_date: (booking.arrival_date + 1).iso8601, breakfasts: 1 })
    workflow.apply!(workflow.confirmation_for(preview))
    sign_in booking.user

    get submitted_order_path(booking.order)
    assert_response :success
    assert_select ".text-amber-800", text: "Booking was adjusted on 15/03/2027"

    get hostel_booking_path(booking)
    assert_response :success
    assert_select "section:has(h2:contains('Booking details'))" do
      assert_select "dt", text: "Arrival"
      assert_select "dt", text: "Departure"
      assert_select "dt", text: "Nights"
      assert_select "dt", text: "1-person room"
      assert_select "dt", text: "Breakfasts per night"
      assert_select "dd", text: "1", count: 2
      assert_select "dd", text: "2", count: 1
    end
    assert_select "section:has(h2:contains('Original purchase'))" do
      assert_select "dd", text: "2", count: 3
      assert_select "p", text: "Original purchase price #{original_price}"
    end
    assert_select "section:has(h2:contains('Booking changes')) li", count: 1 do
      assert_select "span.font-semibold", text: "Booking was changed on 15/03/2027"
      assert_select "span.block", text: "2 breakfasts → 1 breakfast per night"
      assert_select "span.block", text: /Arrival date:.*→/
    end
    assert_select "h2", text: "Order and payment"
    assert_select "dt", text: "Expected refunds from adjustments", count: 0
    assert_select "a[href=?]", submitted_order_path(booking.order)
  end

  test "historical room changes remain readable and later adjustments use the current rooms" do
    booking = nil
    travel_to(Date.new(2027, 1, 15)) do
      booking = create_booking(single_rooms: 2, double_rooms: 0, breakfasts: 2)
      pay_adjustment_order(booking.order)
    end
    product = booking.product.reload
    initial = product.product_adjustments.find_by!(sequence: 0)
    original = initial.new_state.deep_dup
    original_properties = original.fetch("product_properties")
    rooms = { "single_rooms" => 0, "double_rooms" => 1 }
    historical = ProductAdjustment.create_next!(product:, status: "applied", adjustment_type: "change",
      effective_date: Date.new(2027, 2, 1), admin: users(:admin), refund_cents: 5900,
      previous_state: { product_properties: original_properties, reference_price_cents: 31_540 },
      new_state: { product_properties: original_properties.merge(rooms), reference_price_cents: 19_740 })
    booking.update!(rooms)
    previous_history = historical.attributes.deep_dup
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
    preview = workflow.preview(type: "change", effective_date: Date.new(2027, 3, 15),
      changes: { arrival_date: booking.arrival_date + 1, breakfasts: 1 })
    change = workflow.apply!(workflow.confirmation_for(preview))

    assert_equal [19_740, 8885, 5428], [change.previous_state["reference_price_cents"], change.new_state["reference_price_cents"], change.refund_cents]
    assert_equal rooms, booking.reload.attributes.slice(*rooms.keys)
    assert_equal rooms, change.new_state.fetch("product_properties").slice(*rooms.keys)
    assert_equal original, initial.reload.new_state
    assert_equal previous_history, historical.reload.attributes
    assert_equal 31_540, product.reload.price_cents
    assert_equal 31_540, product.order.total_cents
    assert_equal 31_540, product.order.payments.completed.sole.amount_cents

    cancellation = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 4, 1))
    assert_equal 2221, cancellation.refund_cents
    assert_equal rooms, cancellation.new_state.fetch("product_properties").slice(*rooms.keys)

    sign_in booking.user
    get hostel_booking_path(booking)
    assert_response :success
    assert_select "section:has(h2:contains('Booking details')) dt", text: "2-person room"
    assert_select "section:has(h2:contains('Original purchase')) dt", text: "1-person room"
    assert_select "section:has(h2:contains('Booking changes')) li", count: 2
    assert_select "span.block", text: "2 × 1-person room → 0 × 1-person room"
    assert_select "span.block", text: "0 × 2-person room → 1 × 2-person room"
    assert_select "span.block", text: "2 breakfasts → 1 breakfast per night"
  end

  test "new has an element for the live price calculation" do
    sign_in users(:one)

    get new_hostel_booking_path

    assert_select "tbody[data-hostel-booking-target='lines']"
    assert_select "form[data-hostel-booking-labels-value*='Breakfast buffet']"
    assert_select "input[type=submit][value='Book']"
    assert_select "p", text: "This adds a provisional booking to your Shopping basket. You will submit the full order with commitment to pay from the basket."
    assert_select "p", text: "After checkout, you can pay online via Mollie, with support for iDEAL, credit card, PayPal, Bancontact, and more."
    assert_select "form[data-hostel-booking-labels-value*='mixed dorm bed']"
    assert_select "form[data-hostel-booking-labels-value*='female dorm bed']"
    assert_select "dt", text: "Beds"
    assert_select "dt", text: "Guests", count: 0
    assert_select "label", text: /1 bed in a 6-person dorm \(female only\)/
  end

  test "show links an open booking to its order review" do
    booking = create_booking
    sign_in users(:one)

    get hostel_booking_path(booking)

    assert_response :success
    assert_select "a[href=?]", order_path
  end

  test "pay for a draft booking returns to the order review" do
    booking = create_booking
    sign_in users(:one)
    post pay_hostel_booking_path(booking)

    assert_redirected_to order_path
  end

  test "pay for a submitted booking returns to the submitted order review" do
    booking = create_booking
    create_payment(booking, mollie_payment_id: "tr_open")
    sign_in users(:one)

    post pay_hostel_booking_path(booking)

    assert_redirected_to submitted_order_path(booking.order)
  end

  test "pay does not start checkout directly for a submitted booking" do
    booking = nil
    travel_to Time.zone.local(2027, 1, 15) do
      booking = create_booking
      create_payment(booking, mollie_payment_id: "tr_expired")
    end
    sign_in users(:one)
    post pay_hostel_booking_path(booking)

    assert_redirected_to submitted_order_path(booking.order)
    assert_equal ["tr_expired"], booking.payments.pluck(:mollie_payment_id)
  end

  test "pay for a paid booking returns to its submitted order" do
    booking = create_booking
    create_payment(booking, mollie_payment_id: "tr_paid", status: "paid")
    sign_in users(:one)

    post pay_hostel_booking_path(booking)

    assert_redirected_to submitted_order_path(booking.order)
  end

  test "pay returns to submitted order without refreshing Mollie payment directly" do
    booking = create_booking
    create_payment(booking, mollie_payment_id: "tr_paid")
    sign_in users(:one)

    post pay_hostel_booking_path(booking)

    assert_redirected_to submitted_order_path(booking.order)
    assert_equal "open", booking.payments.sole.status
  end

  test "pay does not simulate payment directly from the booking page" do
    booking = create_booking
    sign_in users(:one)

    post pay_hostel_booking_path(booking), params: { simulate_status: "paid" }

    assert_redirected_to order_path
    assert_equal "unpaid", booking.reload.status
  end

  test "webhook updates the booking without authentication" do
    booking = create_booking
    payment = create_payment(booking, mollie_payment_id: "tr_webhook")

    with_mollie_get_stub(OpenStruct.new(id: "tr_webhook", status: "paid", amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "EUR"))) do
      post webhook_payments_path, params: { id: "tr_webhook" }
    end

    assert_response :ok
    assert_equal "paid", booking.reload.status
    assert_equal "paid", payment.reload.status
  end

  test "webhook asks Mollie to retry when fetching the payment fails" do
    original = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |_id| raise Mollie::Exception, "Mollie is down" }

    post webhook_payments_path, params: { id: "tr_unavailable" }

    assert_response :service_unavailable
  ensure
    Mollie::Payment.define_singleton_method(:get, &original)
  end
end

class HostelBookingsControllerTest
  test "overview and detail link booking and order with separate cancellation status" do
    booking = create_booking
    booking.order.update_column(:status, "submitted")
    booking.order.cancel!
    sign_in users(:one)

    get hostel_bookings_path
    assert_response :success
    assert_select "tr[data-controller='clickable-row'] a[href=?]", hostel_booking_path(booking)
    assert_select "a[href=?]", submitted_order_path(booking.order)
    assert_match "Order canceled", response.body
    assert_match "Awaiting payment", response.body
    get hostel_booking_path(booking)
    assert_response :success
    assert_match "Hostel booking ##{booking.id}", response.body
    assert_match "Order canceled", response.body
    assert_select "a[href=?]", hostel_bookings_path
  end
end

class HostelBookingsControllerTest
  test "order details show canceled status only and omit participants" do
    booking = create_booking
    participant = participants(:one).dup
    participant.egd_pin = nil
    participant.uuid = SecureRandom.uuid
    participant.save!
    booking.order.add_participant_ticket!(participant)
    sign_in users(:one)

    get hostel_booking_path(booking)
    assert_response :success
    assert_select "dt", text: "Order status", count: 0
    assert_select "h3", text: "Participants in this order", count: 0

    booking.order.update_column(:status, "submitted")
    booking.order.cancel!
    get hostel_booking_path(booking)
    assert_response :success
    assert_select "dd.font-bold.text-red-700", text: "Order canceled"
    assert_select "h3", text: "Participants in this order", count: 0
  end
end
