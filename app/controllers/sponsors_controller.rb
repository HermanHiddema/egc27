class SponsorsController < ApplicationController
  skip_before_action :authenticate_user!, only: [:index]
  before_action :require_admin!, only: [:new, :create, :edit, :update, :destroy]
  before_action :set_sponsor, only: [:edit, :update, :destroy]

  def index
    @sponsors = Sponsor.with_attached_logo.order(:name)
    if friends_visible?
      @friends_and_donors = Participant.where(id: Donation.select(:participant_id).where(show_in_sponsor_list: true)).or(
        Participant.where(id: FriendMembership.select(:participant_id))
      ).includes({ friend_memberships: { product: { order: :payments } } }, { donations: { product: { order: :payments } } }).order(:last_name, :first_name, :id).select do |participant|
        FriendBenefits.new(participant).active_membership&.show_in_sponsor_list? ||
          participant.donations.any? { |donation| donation.show_in_sponsor_list? && donation.qualifying_payment_status == :valid }
      end
    end
  end

  def new
    @sponsor = Sponsor.new
  end

  def create
    @sponsor = Sponsor.new(sponsor_attributes)

    if @sponsor.save
      redirect_to sponsors_path, notice: "Sponsor was successfully created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @sponsor.update(sponsor_attributes)
      redirect_to sponsors_path, notice: "Sponsor was successfully updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @sponsor.destroy
    redirect_to sponsors_path, notice: "Sponsor was successfully deleted."
  end

  private

  def set_sponsor
    @sponsor = Sponsor.find(params[:id])
  end

  def sponsor_params
    params.require(:sponsor).permit(:name, :website, :description, :logo, social_media_links: {})
  end

  def sponsor_attributes
    attributes = sponsor_params.to_h
    if attributes.key?("social_media_links")
      attributes["social_media_links"] = normalized_social_media_links(attributes["social_media_links"])
    end
    attributes
  end

  def normalized_social_media_links(value)
    return value unless value.is_a?(Hash)

    value.transform_values { |link| link.to_s.strip }.reject { |_platform, link| link.blank? }
  end
end
