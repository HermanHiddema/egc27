require "test_helper"
require "ostruct"

class OrderCorrectionLockTest < ActionDispatch::IntegrationTest
  setup do
    OrderCorrectionLock.set!(true)
  end

  test "blocks registration and basket writes while allowing read-only pages" do
    assert_no_difference "Participant.count" do
      post participants_path, params: { participant: {} }
    end
    assert_response :service_unavailable
    assert_match "temporarily unavailable", response.body

    sign_in users(:one)
    assert_no_difference "Product.count" do
      post add_participant_order_path, params: { participant_id: participants(:one).uuid }
    end
    assert_response :service_unavailable
    get participants_path
    assert_response :success
    assert_no_difference ["Order.count", "ParticipantTicket.count", "Product.count"] do
      get order_path
    end
    assert_response :success
  end

  test "blocks manual admin payments" do
    sign_in users(:admin)
    assert_no_difference "Payment.count" do
      post admin_order_payments_path(orders(:three)), params: { payment: {} }
    end
    assert_response :service_unavailable
  end

  test "Mollie webhooks remain operational" do
    payment = payments(:open_payment)
    visitor = participants(:visitor_one)
    visitor.update_columns(participant_type: "player", ticket_addition_deferred: true)
    original = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |id| OpenStruct.new(id: id, status: "failed") }
    assert_no_difference ["Order.count", "ParticipantTicket.count", "Product.count"] do
      post webhook_payments_path, params: { id: payment.mollie_payment_id }
    end
    assert_response :success
    assert_equal "failed", payment.reload.status
    assert visitor.reload.ticket_addition_deferred?
    assert OrderCorrectionLock.enabled?
  ensure
    Mollie::Payment.define_singleton_method(:get, &original) if original
  end
end
