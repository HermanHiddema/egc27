class Admin::FriendsRecognitionsController < ApplicationController
  before_action :require_admin!
  before_action :set_participant

  def update_membership
    membership = @participant.friend_memberships.find(params[:membership_id])
    membership.update!(params.require(:friend_membership).permit(:show_badge, :show_in_sponsor_list))
    redirect_to admin_friend_membership_path(membership), notice: "Friends recognition preferences updated."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_friend_membership_path(membership), alert: e.record.errors.full_messages.to_sentence
  end

  def update_donation
    donation = @participant.donations.find(params[:donation_id])
    donation.update!(params.require(:donation).permit(:show_in_sponsor_list))
    redirect_to admin_participant_path(@participant), notice: "Donation recognition preference updated."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_participant_path(@participant), alert: e.record.errors.full_messages.to_sentence
  end

  private

  def set_participant
    @participant = Participant.find_by!(uuid: params[:id])
  end
end
