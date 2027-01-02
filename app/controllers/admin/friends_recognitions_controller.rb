class Admin::FriendsRecognitionsController < ApplicationController
  before_action :require_admin!
  before_action :set_participant

  def update_membership
    membership = @participant.friend_memberships.find(params[:membership_id])
    navigation = params[:from_order] == "1" ? helpers.admin_order_product_detail_params : {}
    destination = admin_friend_membership_path(membership, **navigation)
    update_recognition!(membership, params.require(:friend_membership).permit(:show_badge, :show_in_sponsor_list))
    redirect_to destination, notice: "Friends recognition preferences updated."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to destination, alert: e.record.errors.full_messages.to_sentence
  rescue ActiveRecord::RecordNotSaved => e
    redirect_to destination, alert: e.message
  end

  def update_donation
    donation = @participant.donations.find(params[:donation_id])
    update_recognition!(donation, params.require(:donation).permit(:show_in_sponsor_list))
    redirect_to admin_participant_path(@participant), notice: "Donation recognition preference updated."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to admin_participant_path(@participant), alert: e.record.errors.full_messages.to_sentence
  rescue ActiveRecord::RecordNotSaved => e
    redirect_to admin_participant_path(@participant), alert: e.message
  end

  private

  def update_recognition!(item, attributes)
    order = item.order
    raise ActiveRecord::RecordNotSaved, "This product has no Order." unless order

    order.with_lock do
      if order.cancelled? || (order.draft? && !order.editable?)
        raise ActiveRecord::RecordNotSaved, "Recognition cannot be changed while payment is underway or the Order is canceled."
      end
      item.update!(attributes)
      item.product.record_item_update! if order.draft? && item.saved_changes.except("updated_at").any?
    end
  end

  def set_participant
    @participant = Participant.find_by!(uuid: params[:id])
  end
end
