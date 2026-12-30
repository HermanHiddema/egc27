class ParticipantTicketsController < ApplicationController
  def show
    @ticket = ParticipantTicket.joins(:participant, product: :order)
      .where(participants: { user_id: current_user.id }, orders: { user_id: current_user.id })
      .includes(:participant, product: [:product_adjustments, { order: [:payments, :products] }]).find(params[:id])
    @order = @ticket.product.order
    @purchase = ProductPurchaseDetails.new(product: @ticket.product, payment: @order.primary_payment)
  end
end
