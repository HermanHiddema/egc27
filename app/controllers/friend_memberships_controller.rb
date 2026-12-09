class FriendMembershipsController < ApplicationController
  def show
    @membership = FriendMembership.joins(:participant).includes(:participant, product: { order: :payments })
      .where(participants: { user_id: current_user.id }).find(params[:id])
    @product = @membership.product
    raise ActiveRecord::RecordNotFound unless @product && @product.order.user_id == current_user.id
  end
end
