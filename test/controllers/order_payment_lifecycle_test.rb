require "test_helper"
require "ostruct"

class OrderPaymentLifecycleControllerTest < ActionDispatch::IntegrationTest
  setup do
    @participant = participants(:three).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.order
  end

  test "checkout keeps the draft locked and stale user and admin requests cannot edit it" do
    sign_in @participant.user
    original = Mollie::Payment.method(:create)
    Mollie::Payment.define_singleton_method(:create) do |**_params|
      OpenStruct.new(id: "tr_lifecycle", checkout_url: "https://www.mollie.com/checkout")
    end
    post submit_order_path, params: { confirmed_total_cents: @order.total_cents }
    assert_redirected_to "https://www.mollie.com/checkout"
    assert @order.reload.draft?
    assert_equal "open", @order.payments.sole.status
    get order_path
    assert_response :success
    assert_match "Payment is underway", response.body
    assert_select "a[href=?]", "https://help.mollie.com/hc/en-gb/articles/115001488025-What-does-a-transaction-status-mean", text: "Read Mollie's explanation of payment statuses"
    assert_select "form[action=?] button", submit_order_path, text: "Continue payment on Mollie"
    assert_match @participant.first_name, response.body
    assert_select "[data-basket-add-actions]", count: 0
    assert_select "form[action=?]", empty_order_path, count: 0
    assert_no_difference "Product.count" do
      delete empty_order_path
    end
    assert_no_difference ["Product.count", "HostelBooking.count"] do
      post hostel_bookings_path, params: { hostel_booking: { arrival_date: "2027-07-24", departure_date: "2027-07-25", mixed_dorm_beds: 1 } }
    end
    assert_redirected_to order_path

    sign_out @participant.user
    sign_in users(:admin)
    assert_no_difference "Product.count" do
      delete empty_admin_order_path(@order)
    end
    assert_not @order.reload.editable?
  ensure
    Mollie::Payment.define_singleton_method(:create, &original) if original
  end

  test "an admin records a full payment on a draft" do
    sign_in users(:admin)
    get new_admin_order_payment_path(@order)
    assert_response :success
    assert_select "form[action=?]", admin_order_payments_path(@order)
    post admin_order_payments_path(@order), params: { confirmed_total_cents: @order.total_cents,
      payment: { description: "Cash", payment_method: "cash", payment_date: Date.current } }
    assert_redirected_to admin_order_path(@order)
    assert @order.reload.submitted?
    assert @order.payments.sole.paid?
  end

  test "payment return requests review instead of another payment when reconciliation is required" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: "failed", reconciliation_required: true)

    %w[failed open].each do |status|
      payment.update!(status: status)
      get success_payments_path(token: payment.return_token)
      assert_response :success
      assert_match "Please contact the organizers before trying to pay again", response.body
      assert_select "a", text: "Continue payment", count: 0
      assert_select "a", text: "Try again", count: 0
      assert_no_match "Your payment was not completed", response.body
      assert_no_match "Your payment has not been completed", response.body
    end
  end

  test "admin editing explains why a draft with an active payment is locked" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: "pending")
    sign_in users(:admin)
    get edit_admin_order_path(@order)
    assert_redirected_to admin_order_path(@order)
    assert_equal "Order has a payment under way and cannot be edited.", flash[:alert]

    payment.update!(status: "failed")
    get edit_admin_order_path(@order)
    assert_response :success
  end

  test "simulated pending and open payments explain the missing checkout and can be marked paid by an admin" do
    previous_env = Rails.env
    previous_simulation = Rails.application.config.x.payments.simulate_mollie
    Rails.env = "development"
    Rails.application.config.x.payments.simulate_mollie = true
    sign_in @participant.user
    post submit_order_path, params: { confirmed_total_cents: @order.total_cents, simulate_status: "pending" }
    payment = @order.payments.sole
    assert_equal "pending", payment.status
    assert_nil payment.mollie_payment_id

    sign_out @participant.user
    sign_in users(:admin)
    post simulate_webhook_admin_payment_path(payment), params: { event: "open" }
    assert_equal "open", payment.reload.status
    assert_nil payment.mollie_payment_id

    sign_out users(:admin)
    sign_in @participant.user
    get order_path
    assert_response :success
    assert_match "If this payment was simulated", response.body
    assert_select "form[action=?] button", submit_order_path, text: "Continue payment on Mollie", count: 0

    sign_out @participant.user
    sign_in users(:admin)
    post simulate_webhook_admin_payment_path(payment), params: { event: "paid" }
    assert_equal "paid", payment.reload.status
    assert_not payment.reconciliation_required?
    assert @order.reload.submitted?
  ensure
    Rails.env = previous_env
    Rails.application.config.x.payments.simulate_mollie = previous_simulation
  end

  test "a missing checkout URL preserves the provider ID and locks the basket" do
    sign_in @participant.user
    original = Mollie::Payment.method(:create)
    calls = 0
    Mollie::Payment.define_singleton_method(:create) do |**_params|
      calls += 1
      OpenStruct.new(id: "tr_without_url", checkout_url: nil)
    end
    post submit_order_path, params: { confirmed_total_cents: @order.total_cents }
    assert_redirected_to order_path
    assert_equal "tr_without_url", @order.payments.sole.mollie_payment_id
    assert_not @order.reload.editable?
    assert_equal 1, calls
  ensure
    Mollie::Payment.define_singleton_method(:create, &original) if original
  end

  test "processing payments link to Mollie's status explanation without offering another checkout" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", mollie_payment_id: "tr_pending")
    sign_in @participant.user
    %w[pending authorized].each do |status|
      payment.update!(status: status)
      get order_path
      assert_response :success
      assert_select "a[href=?]", "https://help.mollie.com/hc/en-gb/articles/115001488025-What-does-a-transaction-status-mean"
      assert_select "form[action=?] button", submit_order_path, text: "Continue payment on Mollie", count: 0
    end
  end

  test "an unconfirmed checkout without a Mollie ID does not offer a continue action" do
    @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    sign_in @participant.user
    get order_path
    assert_response :success
    assert_match "The payment could not be confirmed", response.body
    assert_select "form[action=?] button", submit_order_path, text: "Continue payment on Mollie", count: 0
  end

  test "an open Mollie payment remains resumable after a simulated pending status" do
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt", status: "pending", mollie_payment_id: "tr_existing")
    previous_env = Rails.env
    original_get = Mollie::Payment.method(:get)
    Rails.env = "development"
    sign_in users(:admin)
    post simulate_webhook_admin_payment_path(payment), params: { event: "open" }
    assert_equal "open", payment.reload.status
    assert_equal "tr_existing", payment.mollie_payment_id

    sign_out users(:admin)
    sign_in @participant.user
    get order_path
    assert_select "form[action=?] button", submit_order_path, text: "Continue payment on Mollie"
    Mollie::Payment.define_singleton_method(:get) do |_id|
      OpenStruct.new(status: "open", checkout_url: "https://www.mollie.com/checkout/existing")
    end
    post submit_order_path
    assert_redirected_to "https://www.mollie.com/checkout/existing"
    assert_equal 1, @order.payments.count
  ensure
    Rails.env = previous_env
    Mollie::Payment.define_singleton_method(:get, &original_get) if original_get
  end

  test "admin recognition changes cannot modify a product during payment" do
    original = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    membership = FriendMembership.create!(participant: @participant, tier: "bronze")
    @order.products.create!(productable: membership)
    @order.payments.create!(amount_cents: @order.total_cents, description: "Attempt")
    sign_in users(:admin)
    patch friend_membership_recognition_admin_participant_path(@participant, membership_id: membership.id),
      params: { friend_membership: { show_badge: "1" } }
    assert_redirected_to admin_friend_membership_path(membership)
    assert_not membership.reload.show_badge?
  ensure
    ENV["FRIENDS_ENABLED"] = original
  end
end
