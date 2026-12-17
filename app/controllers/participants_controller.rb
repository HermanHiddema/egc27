class ParticipantsController < ApplicationController
  include ParticipantRegistrationParameters
  include TurnstileVerifiable

  skip_before_action :authenticate_user!, only: [:index, :new, :create, :show, :egd_search, :egd_registered, :email_registered, :alter_registration]
  before_action :build_participant, only: [:create]
  before_action :set_participant, only: [:show, :edit, :update]
  before_action :require_participant_owner!, only: [:edit, :update]
  before_action :verify_turnstile, only: [:create]
  before_action :refuse_registration_for_existing_account, only: [:create]

  def index
    participants = Participant.includes(:user, { participant_tickets: { product: { order: [:payments, :products] } } }, { friend_memberships: { product: { order: :payments } } })
    @country_filter = params[:country].to_s.upcase.presence
    @sort = permitted_sort
    @direction = permitted_direction

    visible_participants = sorted_participants(participants).select { |participant| participant.status.in?(%w[email_confirmed paid]) }
    @countries = visible_participants.filter_map { |participant| participant.country.presence }.uniq.sort
    @participants = @country_filter.present? ? visible_participants.select { |participant| participant.country == @country_filter } : visible_participants
  end

  def new
    @participant = Participant.new
  end

  def mine
    participants = current_user.participants.includes(
      { participant_tickets: { product: { order: [:payments, :products] } } },
      { friend_memberships: { product: { order: :payments } } }
    )
      .order(last_name: :asc, first_name: :asc, id: :asc).load

    if participants.one?
      redirect_to participant_path(participants.first)
    else
      @participants = participants
    end
  end

  def show
    if user_signed_in? && @participant.user_id != current_user.id
      head :not_found
      return
    end

    @personal_details_visible = user_signed_in? && @participant.user_id == current_user.id
    @has_multiple_participants = @personal_details_visible && current_user.participants.count > 1
    if @personal_details_visible
      @order_products = [@participant.participant_tickets, @participant.friend_memberships, @participant.donations].flat_map do |items|
        items.includes(product: { order: :payments }).filter_map(&:product)
      end.sort_by { |product| [product.created_at, product.id] }.reverse
    end
    @participant_order = @participant.current_order
    @participant_payment_action = @participant_order.payment_action if @participant_order&.submitted?
  end

  def edit
  end

  def update
    if @participant.update(participant_profile_params)
      redirect_to participant_path(@participant), notice: "Participant details updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def create
    ActiveRecord::Base.transaction do
      @participant.user = find_or_create_user_for(@participant)
      @participant.save!
    end

    if register_for_current_user?(@participant)
      notice = "Registration confirmed."
      notice += " You will be able to pay for them once the current Order payment has completed." if @participant.ticket_addition_deferred?
      redirect_to registration_next_step_path(@participant), notice: notice
    else
      begin
        @participant.user.send_confirmation_instructions
        notice = "Registration received. You will receive a confirmation email shortly."
      rescue StandardError => error
        Rails.logger.error("Failed to deliver participant confirmation instructions: #{error.class}")
        notice = "Registration received, but we couldn't send a confirmation email. Please use the resend form on your registration page."
      end

      redirect_to participant_path(@participant), notice: notice
    end
  rescue ActiveRecord::RecordInvalid => error
    if error.record.is_a?(User)
      @participant.user = error.record
      @participant.valid?
    end
    render :new, status: :unprocessable_entity
  rescue ActiveRecord::RecordNotSaved
    if user_signed_in?
      redirect_to order_path, alert: "Payment is underway. Please wait until it finishes before adding a participant."
    else
      @participant.errors.add(:base, "Registration could not be completed. Please try again later.")
      render :new, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique => e
    raise unless duplicate_egd_pin_conflict?(e)

    @participant.errors.add(:egd_pin, "is already registered")
    render :new, status: :unprocessable_entity
  end

  def egd_search
    results = EgdLookupService.new.search(query: params[:q].to_s)
    render json: results
  end

  # Checks whether an EGD entry (by PIN) is already present in the participant
  # list so the registration form can warn against duplicate registrations.
  def egd_registered
    pin = params[:egd_pin].to_s.strip
    registered = pin.present? && Participant.exists?(egd_pin: pin)

    payload = { registered: registered }
    payload[:alter_url] = alter_registration_participants_path(egd_pin: pin) if registered

    render json: payload
  end

  # Checks whether the entered registration email already belongs to an account
  # so the public form can warn guests before they submit the full registration.
  def email_registered
    user = existing_user_for_email(params[:email])

    response.set_header("Cache-Control", "no-store")
    render json: email_registered_payload_for(user)
  end

  # Entry point for someone who tried to register an EGD entry that already
  # exists. Routes them to re-access the existing account without exposing the
  # account email address on a public page.
  def alter_registration
    pin = params[:egd_pin].to_s.strip
    @participant = pin.present? ? Participant.find_by(egd_pin: pin) : nil

    if @participant.nil?
      redirect_to new_participant_path, alert: "We couldn't find a registration for that EGD entry."
      return
    end

    user = @participant.user

    if user && !user.confirmed?
      redirect_to new_user_confirmation_path, notice: "Please confirm your email address to continue."
    else
      redirect_to new_user_session_path, notice: "Login to alter your registration"
    end
  end

  private

  def require_participant_owner!
    head :not_found unless @participant.user_id == current_user.id
  end

  def participant_profile_params
    attributes = [:gender, :country, :club, :image_use_consent]
    attributes.concat([:age_group, :attendance_option]) if @participant.visitor?
    params.require(:participant).permit(*attributes)
  end

  # True when a signed-in (already confirmed) user is registering a participant
  # under their own account. The registration email is pre-filled and locked to
  # the current user's address, so the ownership is already verified and no
  # separate email confirmation is required. The user_id match is the
  # authoritative ownership check; the normalized email comparison is an extra
  # guard consistent with how accounts are looked up during registration.
  def register_for_current_user?(participant)
    user_signed_in? &&
      current_user.confirmed? &&
      participant.user_id == current_user.id &&
      normalize_email(participant.email) == normalize_email(current_user.email)
  end

  # An email address that already has an account may only be used for further
  # registrations by the owner of that account, so guests registering with such
  # an address are refused and asked to sign in first. Runs after the Turnstile
  # check so the response can't be used to probe for existing accounts.
  def refuse_registration_for_existing_account
    return if user_signed_in?

    user = existing_user_for_email(@participant.email)
    return if user.nil?

    redirect_to existing_account_action_url_for(user),
      alert: existing_account_alert_for(user)
  end

  def normalize_email(email)
    email.to_s.strip.downcase
  end

  def existing_user_for_email(email)
    normalized_email = normalize_email(email)
    return if normalized_email.blank?

    User.find_by(email: normalized_email)
  end

  def existing_account_alert_for(user)
    if user.confirmed?
      "An account with that email address already exists. Please log in first to register another participant."
    else
      "That email address is already registered, and a confirmation email was sent. Please open that email and confirm your email address to continue. If you cannot find the email, make sure to check your spam folder."
    end
  end

  def existing_account_action_url_for(user)
    user.confirmed? ? new_user_session_path : new_user_confirmation_path
  end

  def email_registered_payload_for(user)
    return { registered: false } if user.nil?

    {
      registered: true,
      message: existing_account_alert_for(user),
      action_url: existing_account_action_url_for(user),
      action_label: user.confirmed? ? "Log in first" : "Resend confirmation instructions"
    }
  end

  # Confirmed players continue through their draft Order; visitors go to their
  # registration page because they do not need a ticket.
  def registration_next_step_path(participant)
    return order_path if params[:return_to] == order_path && participant.player?

    if participant.player?
      order_path
    else
      participant_path(participant)
    end
  end

  def set_participant
    @participant = Participant.find_by!(uuid: params[:id])
  end

  def permitted_sort
    %w[name country club rank rating].include?(params[:sort]) ? params[:sort] : "rank"
  end

  def permitted_direction
    return params[:direction].to_sym if %w[asc desc].include?(params[:direction])

    # Default ordering (no explicit sort) is descending; column clicks default to ascending.
    %w[name country club rank rating].include?(params[:sort]) ? :asc : :desc
  end

  def sorted_participants(participants)
    table = Participant.arel_table

    clauses =
      case @sort
      when "country"
        [ordered(table[:country])]
      when "club"
        [ordered(nullif_blank(table[:club]))]
      when "rank"
        [ordered(table[:rank]), ordered(table[:rating])]
      when "rating"
        [ordered(table[:rating])]
      else
        [ordered(table[:last_name]), ordered(table[:first_name])]
      end

    participants.order(*clauses, table[:last_name].asc, table[:first_name].asc, table[:id].asc)
  end

  def ordered(column)
    ordering = @direction == :desc ? column.desc : column.asc
    ordering.nulls_last
  end

  def nullif_blank(column)
    Arel::Nodes::NamedFunction.new("NULLIF", [column, Arel::Nodes.build_quoted("")])
  end

  def find_or_create_user_for(participant)
    email = participant.email.to_s.strip.downcase
    return nil if email.blank?

    User.find_by(email: email) || begin
      User.transaction(requires_new: true) { create_user_for(email, participant) }
    rescue ActiveRecord::RecordNotUnique
      User.find_by(email: email)
    end
  end

  def create_user_for(email, participant)
    user = User.new(
      email: email,
      full_name: "#{participant.first_name} #{participant.last_name}".strip,
      skip_password_validation: true
    )
    user.registration_participant = participant
    # Send after the participant is saved so the email includes its details.
    user.skip_confirmation_notification!
    user.save!
    user
  end

  def duplicate_egd_pin_conflict?(error)
    @participant&.egd_pin.present? &&
      duplicate_egd_pin_constraint?(error)
  end

  def duplicate_egd_pin_constraint?(error)
    constraint_name = unique_constraint_name_from(error)
    constraint_name == "index_participants_on_egd_pin" || error.message.include?("index_participants_on_egd_pin")
  end

  def unique_constraint_name_from(error)
    result = error.cause&.respond_to?(:result) ? error.cause.result : nil
    return unless result.respond_to?(:error_field)

    result.error_field(PG::Result::PG_DIAG_CONSTRAINT_NAME)
  end

  def build_participant
    @participant = Participant.new(participant_params)
    @participant.email = current_user.email if user_signed_in?
  end
end
