class FriendsPurchasesController < ApplicationController
  def index
    @memberships = FriendMembership.joins(:participant, :product).where(participants: { user_id: current_user.id }, products: { order_id: current_user.orders.select(:id) }).includes(:participant, product: { order: :payments }).order(created_at: :desc, id: :desc)
    @donations = Donation.joins(:participant, :product).where(participants: { user_id: current_user.id }, products: { order_id: current_user.orders.select(:id) }).includes(:participant, product: { order: :payments }).order(created_at: :desc, id: :desc)
  end
end
