require "test_helper"
require "stringio"

class Admin::HistoricalOrderSettlementsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @participant = participants(:unconfirmed)
    @order = @participant.order
    booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    booking.order.update_column(:status, "submitted")
    OrderCorrectionLock.set!(true)
    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    OrderCorrectionLock.set!(false)
    @order.reload
  end

  test "only an administrator can access the settlement form" do
    sign_in users(:one)
    get new_admin_order_historical_order_settlement_path(@order)
    assert_redirected_to root_path
    assert @order.reload.cancelled?
  end

  test "settlement requires explicit confirmation and retains the audit actor" do
    sign_in users(:admin)
    get new_admin_order_historical_order_settlement_path(@order)
    assert_response :success
    replacement = @participant.reload.draft_ticket.product
    assert_select "li", text: /Product ##{replacement.id}/
    params = { confirmed_total_cents: @order.total_cents, conflicting_product_ids: [replacement.id],
      payment: { reference: "Cash receipt 42", description: "Historical settlement", payment_method: "cash", payment_date: Date.current.iso8601 } }

    assert_no_difference "Payment.count" do
      post admin_order_historical_order_settlement_path(@order), params: params
    end
    assert @order.reload.cancelled?

    assert_difference "Payment.count", 1 do
      post admin_order_historical_order_settlement_path(@order), params: params.merge(confirmed: "1")
    end
    assert_redirected_to admin_order_path(@order)
    assert @order.reload.submitted?
    assert_equal users(:admin).id.to_s, @order.payments.sole.versions.last.whodunnit
  end
end
