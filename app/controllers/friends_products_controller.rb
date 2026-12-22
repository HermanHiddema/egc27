class FriendsProductsController < ApplicationController
  before_action :require_available!
  before_action :set_order
  before_action :set_friends_return_destination
  before_action :set_participants

  def new_donation
    suppress_prompt_on_return
    @form_values = { show_in_sponsor_list: "1" }
    @form_values[:participant_id] = @participants.find { |participant| participant.uuid == params[:participant_id] }&.uuid if params[:participant_id].present?
    render :new_donation
  end

  def create_donation
    attrs = @form_values = params.require(:donation).permit(:participant_id, :amount_option, :custom_amount, :show_in_sponsor_list)
    missing = []
    missing << "a participant" if attrs[:participant_id].blank?
    missing << "a donation amount" if attrs[:amount_option].blank?
    missing_custom_amount = attrs[:amount_option] == "other" && attrs[:custom_amount].blank?
    if missing.any? && missing_custom_amount
      raise ArgumentError, "Choose #{missing.to_sentence} and enter the other donation amount in euros."
    end
    raise ArgumentError, "Choose #{missing.to_sentence}." if missing.any?
    raise ArgumentError, "Enter the other donation amount in euros." if missing_custom_amount

    participant = @order.user.participants.find_by!(uuid: attrs[:participant_id])
    unless attrs[:amount_option].in?(%w[20 50 100 other])
      raise ArgumentError, "Choose a preset donation amount or Other."
    end
    amount = attrs[:amount_option] == "other" ? attrs[:custom_amount] : attrs[:amount_option]
    cents = whole_euro_amount_cents(amount)
    FriendsPurchaseService.add_donation!(order: @order, participant:, amount_cents: cents, actor: current_user,
      show_in_sponsor_list: attrs[:show_in_sponsor_list] == "1")
    flash[:friends_prompt_dismissed] = true
    redirect_to basket_path, notice: "Donation added to the shopping basket."
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    flash.now[:alert] = e.message
    suppress_prompt_on_return
    render :new_donation, status: :unprocessable_entity
  end

  def new_membership
    suppress_prompt_on_return
    @form_values = { tier: FriendsProgram::TIERS.key?(params[:tier]) ? params[:tier] : "bronze", show_badge: "1", show_in_sponsor_list: "1" }
    @form_values[:participant_id] = @participants.find { |participant| participant.uuid == params[:participant_id] }&.uuid if params[:participant_id].present?
    render :new_membership
  end

  def create_membership
    attrs = @form_values = params.require(:friend_membership).permit(:participant_id, :tier, :show_badge, :show_in_sponsor_list)
    missing = []
    missing << "a participant" if attrs[:participant_id].blank?
    missing << "a Friends tier" if attrs[:tier].blank?
    raise ArgumentError, "Choose #{missing.to_sentence}." if missing.any?

    participant = @order.user.participants.find_by!(uuid: attrs[:participant_id])
    FriendsPurchaseService.add_membership!(order: @order, participant:, tier: attrs[:tier], actor: current_user,
      show_badge: attrs[:show_badge] == "1", show_in_sponsor_list: attrs[:show_in_sponsor_list] == "1")
    flash[:friends_prompt_dismissed] = true
    redirect_to basket_path, notice: "Friends membership added to the shopping basket."
  rescue ArgumentError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    flash.now[:alert] = e.message
    suppress_prompt_on_return
    render :new_membership, status: :unprocessable_entity
  end

  private

  def suppress_prompt_on_return
    return if controller_path.start_with?("admin/")
    return if request.headers["Purpose"] == "prefetch" || request.headers["X-Sec-Purpose"].to_s.include?("prefetch") || request.headers["Sec-Purpose"].to_s.include?("prefetch")

    if @return_to_friends
      session[:friends_prompt_direct_form_return_for_user_id] = current_user.id
    else
      session[:friends_prompt_suppressed_for_user_id] = current_user.id
    end
  end

  def set_participants
    @participants = @order.user.participants.includes(friend_memberships: { product: { order: :payments } }).order(:last_name, :first_name).to_a
    @default_participant_id = if controller_path.start_with?("admin/")
      @participants.first.uuid if @participants.one?
    elsif action_name.in?(%w[new_donation create_donation])
      @participants.min_by { |participant| [participant.created_at, participant.id] }&.uuid
    else
      @participants.select { |participant| participant.friend_memberships.empty? }.min_by { |participant| [participant.created_at, participant.id] }&.uuid
    end
  end

  def set_friends_return_destination
    @return_to_friends = params[:from] == "friends"
  end

  def set_order
    @order = current_user.orders.drafts.first || current_user.orders.build(status: "draft")
  end

  def require_available!
    head :not_found unless FriendsProgram.enabled? || current_user.admin?
  end

  def basket_path
    order_path
  end

  def whole_euro_amount_cents(value)
    amount = value.to_s
    unless amount.match?(/\A[0-9]+\z/) && amount.to_i.between?(1, 1_000_000)
      raise ArgumentError, "Enter a positive whole euro amount."
    end

    amount.to_i * 100
  end
end
