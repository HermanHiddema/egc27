class Admin::HistoricalOrderSettlementsController < ApplicationController
  include EuropeanDateParameters
  before_action :require_admin!
  before_action :set_order

  def new
    @payment = @order.payments.build(payment_date: Date.current, payment_method: "bank_transfer", description: "Historical Order settlement")
    @conflicts = HistoricalOrderSettlement.new(@order).conflicting_draft_products
  end

  def create
    raise HistoricalOrderSettlement::Conflict, "Confirm the correction and removal of the listed products." unless params[:confirmed] == "1"

    attributes = normalize_european_dates(params.require(:payment).permit(:reference, :description, :payment_method, :payment_date), dates: [:payment_date]).to_h.symbolize_keys
    HistoricalOrderSettlement.new(@order).settle!(attributes: attributes, confirmed_product_ids: params[:conflicting_product_ids],
      confirmed_total_cents: params[:confirmed_total_cents])
    redirect_to admin_order_path(@order), notice: "Historical Order settled with a full manual payment."
  rescue HistoricalOrderSettlement::Conflict, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => error
    redirect_to new_admin_order_historical_order_settlement_path(@order), alert: error.message, status: :see_other
  end

  private

  def set_order
    @order = Order.find(params[:order_id])
    head :not_found unless @order.cancelled? && HistoricalOrderCorrection.exists?(order: @order)
  end
end
