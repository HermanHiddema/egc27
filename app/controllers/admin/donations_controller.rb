class Admin::DonationsController < ApplicationController
  before_action :require_admin!

  def show
    @donation = Donation.includes(:participant, product: { order: :payments }).find(params[:id])
    @product = @donation.product
    raise ActiveRecord::RecordNotFound unless @product
  end
end
