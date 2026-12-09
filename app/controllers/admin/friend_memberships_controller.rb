class Admin::FriendMembershipsController < ApplicationController
  before_action :require_admin!

  def show
    @membership = FriendMembership.includes(:participant, product: { order: :payments }).find(params[:id])
    @product = @membership.product
    raise ActiveRecord::RecordNotFound unless @product

    @active_membership = FriendBenefits.new(@membership.participant).active_membership
  end
end
