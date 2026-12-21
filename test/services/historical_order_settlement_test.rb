require "test_helper"
require "stringio"

class HistoricalOrderSettlementTest < ActiveSupport::TestCase
  setup do
    @participant = participants(:unconfirmed)
    @order = @participant.order
    booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    booking.order.update_column(:status, "submitted")
    OrderCorrectionLock.set!(true)
    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    OrderCorrectionLock.set!(false)
    @order.reload
    @service = HistoricalOrderSettlement.new(@order)
    @attributes = { reference: "Cash receipt 42", description: "Historical settlement", payment_method: "cash", payment_date: Date.current }
  end

  test "settlement requires the reviewed conflicts and complete amount" do
    replacement = @participant.reload.draft_ticket.product
    assert_equal [replacement.id], @service.conflicting_draft_products.map(&:id)
    assert_raises(HistoricalOrderSettlement::Conflict) do
      @service.settle!(attributes: @attributes, confirmed_product_ids: [], confirmed_total_cents: @order.total_cents)
    end
    assert_raises(HistoricalOrderSettlement::Conflict) do
      @service.settle!(attributes: @attributes, confirmed_product_ids: [replacement.id], confirmed_total_cents: @order.total_cents - 1)
    end
    assert @order.reload.cancelled?
    assert Product.exists?(replacement.id)

    assert_difference "Payment.count", 1 do
      @service.settle!(attributes: @attributes, confirmed_product_ids: [replacement.id], confirmed_total_cents: @order.total_cents)
    end
    assert @order.reload.submitted?
    assert_nil @order.cancelled_at
    assert @order.payments.sole.paid?
    assert_equal "Cash receipt 42", @order.payments.sole.reference
    assert_not Product.exists?(replacement.id)
    assert_equal "paid", @participant.reload.status
    assert_raises(HistoricalOrderSettlement::Conflict) do
      @service.settle!(attributes: @attributes, confirmed_product_ids: [], confirmed_total_cents: @order.total_cents)
    end
  end

  test "a locked replacement basket blocks settlement" do
    draft = @participant.reload.draft_ticket.order
    draft.payments.create!(amount_cents: draft.total_cents, description: "Checkout", status: "open")
    assert_raises(HistoricalOrderSettlement::Conflict) do
      @service.settle!(attributes: @attributes, confirmed_product_ids: [draft.products.sole.id], confirmed_total_cents: @order.total_cents)
    end
    assert @order.reload.cancelled?
  end
end
