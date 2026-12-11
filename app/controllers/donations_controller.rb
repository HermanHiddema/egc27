class DonationsController < ApplicationController
  def show
    @donation = Donation.joins(:participant, :product).where(participants: { user_id: current_user.id }, products: { order_id: current_user.orders.select(:id) }).includes(:participant, product: { order: :payments }).find(params[:id])
    @product = @donation.product
  end
end
