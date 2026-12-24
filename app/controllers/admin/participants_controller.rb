class Admin::ParticipantsController < ApplicationController
  SORT_COLUMNS = %w[number name email country rank status].freeze
  STATUS_FILTERS = Participant::STATUSES
  PARTICIPANT_TYPES = %w[player visitor].freeze

  before_action :require_admin!
  before_action :set_participant, only: [:show, :edit, :update, :destroy, :add_payment]
  before_action :set_overview_params, only: [:index, :show, :edit, :update, :destroy]

  def add_payment
    return redirect_to admin_participant_path(@participant), alert: "Only players can purchase a ticket." unless @participant.player?
    return redirect_to admin_participant_path(@participant), alert: "This participant already has a valid paid ticket." if @participant.valid_admission?

    orders = @participant.participant_tickets.where(invalidated_at: nil).joins(product: :order).where(orders: { cancelled_at: nil, status: "submitted" }).includes(product: { order: :payments }).map { |ticket| ticket.order }.compact.uniq.select { |order| order.payments.none?(&:paid?) }
    if orders.many?
      @payment_orders = orders
      render "admin/participants/select_payment_order"
      return
    elsif orders.one?
      return redirect_to admin_order_path(orders.first), notice: "Review the entire Order before arranging payment."
    end

    order = nil
    @participant.user.with_lock do
      if (draft = @participant.user.orders.drafts.first)
        return redirect_to edit_admin_order_path(draft), alert: "The participant's User already has draft Order ##{draft.id}. Review it before creating another Order."
      end
      raise ActiveRecord::RecordNotSaved, "Participant cannot purchase another ticket." unless @participant.can_purchase_ticket?
      order = @participant.user.orders.create!(status: "draft")
      @participant.participant_tickets.create!
      order.reload
      raise ActiveRecord::RecordNotSaved, "The ticket could not be added to its new draft Order." unless order.products.exists?
    end
    redirect_to edit_admin_order_path(order), notice: "Review the new ticket Order before submitting it."
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    redirect_to admin_participant_path(@participant), alert: e.message
  end

  def index
    participants = Participant.includes(:user, participant_tickets: { product: { order: [:payments, :products] } })

    @countries = Participant.where.not(country: [nil, ""]).distinct.order(:country).pluck(:country)
    @country_filter = params[:country].to_s.upcase.presence
    @status_filters = @overview_params[:status] || []
    @type_filter = PARTICIPANT_TYPES.include?(params[:type]) ? params[:type] : nil
    @name_filter = params[:name].to_s.strip
    @sort = permitted_sort
    @direction = permitted_direction

    participants = participants.where(country: @country_filter) if @country_filter.present?
    participants = participants.where(participant_type: @type_filter) if @type_filter.present?
    if @name_filter.present?
      name = "%#{ActiveRecord::Base.sanitize_sql_like(@name_filter)}%"
      participants = participants.where(
        "first_name ILIKE :name OR last_name ILIKE :name OR CONCAT_WS(' ', first_name, last_name) ILIKE :name",
        name: name
      )
    end

    @participants = sorted_participants(participants).to_a
    @participants.select! { |participant| @status_filters.include?(participant.status) } if @status_filters.any?
    if @sort == "status"
      @participants.sort_by! do |participant|
        index = Participant::STATUSES.index(participant.status)
        [@direction == :desc ? -index : index, participant.last_name, participant.first_name, participant.id]
      end
    end
    @registration_notices = RegistrationNotices.new(@participants)
    if @overview_params[:notices].present?
      @participants.select! { |participant| RegistrationNotices.any?(@registration_notices.for(participant)) == (@overview_params[:notices] == "yes") }
    end
  end

  def show
    @participant = Participant.includes(:user, participant_tickets: { product: { order: [:payments, :products] } }).find(@participant.id)
    @tickets = @participant.participant_tickets.sort_by { |ticket| [ticket.created_at, ticket.id] }.reverse
    @valid_ticket = @tickets.find(&:valid_admission?)
    @order_products = @tickets.filter_map(&:product)
    @order_products.concat(@participant.donations.includes(product: { order: :payments }).filter_map(&:product))
    @order_products.concat(@participant.friend_memberships.includes(product: { order: :payments }).filter_map(&:product))
    @order_products.select!(&:order)
    @order_products.sort_by! { |product| [product.created_at, product.id] }.reverse!
    @registration_notices = RegistrationNotices.new([@participant])
  end

  def edit
  end

  # Queues a background refresh of rank and rating from the European Go
  # Database for every participant with a valid EGD pin.
  def sync_egd
    EgdSyncJob.perform_later
    redirect_to admin_participants_path, notice: "EGD synchronization has been started."
  end

  def update
    saved = false
    Participant.transaction do
      order_ids = Product.where(productable_type: "ParticipantTicket", productable_id: @participant.participant_tickets.select(:id)).select(:order_id)
      orders = Order.where(id: order_ids).order(:id).lock.to_a
      attrs = participant_params
      pricing_changed = (attrs[:age_group].present? && attrs[:age_group] != @participant.age_group) ||
        (attrs[:attendance_option].present? && attrs[:attendance_option] != @participant.attendance_option) ||
        (attrs[:participant_type].present? && attrs[:participant_type] != @participant.participant_type)
      if pricing_changed && orders.any? { |order| order.payments.pending_or_open.exists? || order.payments.where(reconciliation_required: true).exists? }
        @participant.errors.add(:base, "Attendance, age group and participant type cannot change while payment is underway or needs review.")
      else
        saved = @participant.update(attrs)
      end
    end
    if saved
      notice = "Participant was successfully updated."
      notice += " The ticket will be added when the shopping basket is editable." if @participant.ticket_addition_deferred?
      redirect_to admin_participants_path(**@overview_params), notice: notice
    else
      render :edit, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotSaved => e
    @participant.errors.add(:base, e.message)
    render :edit, status: :unprocessable_entity
  end

  def destroy
    unless @participant.deletable?
      alert = if @participant.charged_back?
        "Participants with charged-back payments cannot be deleted."
      elsif @participant.donations.exists? || @participant.friend_memberships.exists?
        "Participants with Donations or Friends memberships cannot be deleted while those products exist."
      elsif @participant.refunded?
        "Participants with refunded payments cannot be deleted."
      elsif @participant.paid?
        "Participants with a successful payment cannot be deleted."
      elsif @participant.blocking_payments?
        "Participants with an open or pending payment cannot be deleted."
      elsif @participant.retained_ticket_order?
        "Participants with tickets in submitted or canceled Orders cannot be deleted because Order history is retained."
      else
        "Participants with an open or pending payment cannot be deleted."
      end
      redirect_to admin_participants_path(**@overview_params), alert: alert
      return
    end

    user = @participant.user
    last_participant_for_user = @participant.only_participant_for_user?
    delete_user_requested = ActiveModel::Type::Boolean.new.cast(params[:delete_user])
    eligible_for_account_delete = user.present? && user != current_user && last_participant_for_user && user.account_deletable?
    delete_user = delete_user_requested && eligible_for_account_delete

    ActiveRecord::Base.transaction do
      @participant.destroy!
      user.destroy! if delete_user
    end

    notice = if delete_user
      "Participant and user account were successfully deleted."
    elsif delete_user_requested && user.present? && last_participant_for_user && !eligible_for_account_delete
      "Participant was successfully deleted. The user account was kept."
    else
      "Participant was successfully deleted."
    end
    redirect_to admin_participants_path(**@overview_params), notice: notice
  end

  private

  def set_overview_params
    statuses = Array(params[:status]).select { |value| value.is_a?(String) && STATUS_FILTERS.include?(value) }.uniq
    @overview_params = {
      country: params[:country].to_s.upcase.presence,
      type: PARTICIPANT_TYPES.include?(params[:type]) ? params[:type] : nil,
      name: params[:name].to_s.strip.presence,
      status: statuses.presence,
      notices: %w[yes no].include?(params[:notices]) ? params[:notices] : nil,
      sort: SORT_COLUMNS.include?(params[:sort]) ? params[:sort] : nil,
      direction: %w[asc desc].include?(params[:direction]) ? params[:direction] : nil
    }.compact
  end

  def set_participant
    @participant = Participant.find_by!(uuid: params[:id])
  end

  def permitted_sort
    SORT_COLUMNS.include?(params[:sort]) ? params[:sort] : "name"
  end

  def permitted_direction
    return params[:direction].to_sym if %w[asc desc].include?(params[:direction])

    # Default ordering (no explicit sort) is ascending; column clicks default to ascending too.
    :asc
  end

  def sorted_participants(participants)
    table = Participant.arel_table

    clauses =
      case @sort
      when "number"
        [ordered(table[:id])]
      when "email"
        [ordered(nullif_blank(table[:email]))]
      when "country"
        [ordered(table[:country])]
      when "club"
        [ordered(nullif_blank(table[:club]))]
      when "type"
        [ordered(table[:participant_type])]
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

  def participant_params
    params.require(:participant).permit(:first_name, :last_name, :participant_type, :age_group, :country, :club, :rank, :egd_pin, :gender, :phone, :image_use_consent, :attendance_option, :admin_status)
  end
end
