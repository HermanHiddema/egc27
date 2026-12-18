class OrdersController < ApplicationController
  include ParticipantTicketEditing

  before_action :set_basket_order, only: [:show, :new_participant]
  before_action :set_draft_order, only: [:edit_product, :update_product, :remove_product, :empty, :submit, :cancel]
  before_action :set_submitted_order, only: [:show_submitted, :pay_submitted]

  def show
    if params[:from_friends_form] == "1"
      flash[:friends_prompt_dismissed] = true
      return redirect_to order_path, status: :see_other
    end

    @requires_confirmation = ticket_products? && !current_user.confirmed?
    old_benefits_versions = draft_benefits_versions
    OrderRepricingService.call(order: @order, date: Date.current) if @order.persisted? && !@requires_confirmation
    if old_benefits_versions != draft_benefits_versions && flash[:friends_benefits_changed] != "alert"
      flash.now[:notice] = "Friends benefits changed. Please review the updated package before checkout."
      flash.now[:friends_benefits_changed] = "notice"
    end
    @products = @order.products.includes(:productable)
    prepare_friends_prompt
    @show_simulation_controls = mollie_simulation_enabled? && !@order.closed? && !@requires_confirmation
  end

  def friends_prompt
    current_user.update!(friends_prompt_opted_out: true) if params[:opt_out] == "1"
    if params[:choice] == "show"
      participant = current_user.participants.find_by(uuid: params[:participant_id])
      redirect_to new_membership_order_path(participant_id: participant&.uuid), status: :see_other
    else
      flash[:friends_prompt_dismissed] = true
      redirect_to(params[:visitor_prompt] == "1" && (participant = current_user.participants.find_by(uuid: params[:participant_id])) ? participant_path(participant) : order_path, status: :see_other)
    end
  end

  def index
    orders = current_user.orders.history
    orders = orders.where(cancelled_at: nil).where.not(id: Payment.completed.select(:order_id)) if params[:outstanding] == "1"
    @orders = orders.includes(:payments, products: :productable).order(created_at: :desc, id: :desc).to_a
    preload_order_display_associations(@orders)
    @display_totals = @orders.to_h do |order|
      total = if order.payment_action.in?([:pay, :retry])
        OrderRepricingService.preview_total_cents(order:, date: Date.current)
      else
        order.display_total_cents
      end
      [order.id, total]
    end
    @orders_with_changed_totals = @orders.filter_map do |order|
      next unless order.payment_action.in?([:pay, :retry])

      last_payment = order.payments.max_by { |payment| [payment.created_at, payment.id] }
      order.id if last_payment && last_payment.amount_cents != @display_totals[order.id]
    end
    @show_simulation_controls = mollie_simulation_enabled?
  end

  def dismiss_outstanding_notification
    dismiss_outstanding_orders!
    redirect_back fallback_location: submitted_orders_path(outstanding: 1), status: :see_other
  end

  def new_participant
    @participants = current_user.participants.includes(:participant_tickets).order(:last_name, :first_name)
    @retryable_participants = @participants.select do |participant|
      participant.draft_ticket.nil? && participant.retryable_ticket.present?
    end
    @eligible_participants = @participants.select do |participant|
      participant.draft_ticket.nil? && participant.retryable_ticket.nil? && participant.can_purchase_ticket?
    end
  end

  def show_submitted
    @total_changed_since_last_payment_attempt = reprice_orders_for_display([@order]).include?(@order.id)
    @products = @order.products_for_display
    @latest_payment = @order.payments.order(created_at: :desc, id: :desc).first
    @payments = @order.payments.order(created_at: :desc, id: :desc)
    @show_simulation_controls = mollie_simulation_enabled? && @order.payment_action.in?([:pay, :retry])
    render :show
  end

  def add_participant
    participant = current_user.participants.find_by!(uuid: params[:participant_id])
    if participant.draft_ticket&.product&.order&.draft?
      return redirect_to order_path, notice: "This participant already has a ticket in your shopping basket."
    end
    if participant.retryable_ticket.present? && participant.retryable_ticket.order.submitted?
      return redirect_to submitted_order_path(participant.retryable_ticket.order),
        notice: "Please pay Order #{participant.retryable_ticket.order.id} to complete payment for this participant."
    end
    Order.transaction do
      @order = current_user.draft_order!
      @order.add_participant_ticket!(participant)
    end
    redirect_to order_path, notice: "Ticket added to your shopping basket."
  rescue ActiveRecord::RecordNotSaved, ActiveRecord::RecordInvalid => e
    redirect_to order_path, alert: e.message
  end

  def edit_product
    @product = @order.products.includes(:productable).find(params[:product_id])
    return head :not_found unless @product.productable.is_a?(ParticipantTicket)

    @participant = @product.productable.participant
    head :not_found unless @participant.user_id == current_user.id
  end

  def update_product
    product = @order.products.includes(:productable).find(params[:product_id])
    return head :not_found unless product.productable.is_a?(ParticipantTicket)

    participant = product.productable.participant
    return head :not_found unless participant.user_id == current_user.id

    updated = update_participant_ticket(product)

    if updated
      redirect_to order_path, notice: "Ticket details updated."
    else
      @product = product
      @participant = participant
      render :edit_product, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotSaved => e
    redirect_to order_path, alert: e.message
  end

  def remove_product
    @order.remove_basket_product!(params[:product_id])
    flash[:friends_prompt_dismissed] = true
    redirect_to order_path, notice: "Item removed from your shopping basket."
  rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordNotSaved => e
    redirect_to order_path, alert: e.message
  end

  def empty
    @order.empty_basket!
    flash[:friends_prompt_dismissed] = true
    redirect_to order_path, notice: "Your shopping basket is empty."
  rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordNotSaved => e
    redirect_to order_path, alert: e.message
  end

  def cancel
    @order.with_lock { @order.destroy! }
    redirect_to root_path, notice: "Your draft order was cancelled. Its items have been removed."
  rescue ActiveRecord::RecordNotDestroyed => e
    redirect_to submitted_order_path(@order), alert: e.message
  end

  def submit
    if ticket_products? && !current_user.confirmed?
      return redirect_to order_path, alert: "Please confirm your email address before paying for tickets."
    end

    old_total = params[:confirmed_total_cents].to_i
    @order.with_lock do
      return start_checkout if active_payment?
      @order.prepare_for_payment!
      OrderRepricingService.call(order: @order, date: Date.current)
      if confirmed_benefits_versions != @order.membership_benefits_versions
        flash[:friends_benefits_changed] = "alert"
        return redirect_to order_path, alert: "Friends benefits changed. Please review the updated package before checkout."
      end
      if old_total != @order.total_cents
        return redirect_to order_path, alert: "Prices changed. Please review the updated total and confirm checkout again."
      end
      create_payment_for_order! unless @order.payments.pending_or_open.exists?
    end
    return simulate_order_payment! if simulate_mollie_payment?

    start_checkout
  rescue ActiveRecord::RecordInvalid => e
    destination = @order.submitted? ? submitted_order_path(@order) : order_path
    redirect_to destination, alert: e.record.errors.full_messages.to_sentence
  rescue Mollie::Exception => e
    discard_unstarted_payment
    redirect_to order_path, alert: "Payment could not be confirmed. Your basket is locked while the payment is checked; please contact the organizers."
  rescue ActiveRecord::RecordNotSaved => e
    redirect_to order_path, alert: e.message
  end

  def pay_submitted
    if (message = @order.friends_purchase_error)
      return redirect_to submitted_order_path(@order), alert: message
    end
    @order.with_lock do
      action = @order.payment_action
      if action == :closed
        redirect_to submitted_order_path(@order), notice: "This Order is closed."
      elsif action == :pending
        redirect_to submitted_order_path(@order), notice: "Your payment is already being processed."
      else
        OrderRepricingService.call(order: @order, date: Date.current) unless action == :resume
        if action != :resume && (params[:confirmed_total_cents].blank? || params[:confirmed_total_cents].to_i != @order.total_cents)
          redirect_to submitted_order_path(@order), alert: "The Order total has changed. Please review the updated total before paying."
        elsif simulate_mollie_payment? && action != :resume
          simulate_order_payment!
        else
          start_checkout
        end
      end
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to submitted_order_path(@order), alert: e.record.errors.full_messages.to_sentence
  rescue Mollie::Exception => e
    discard_unstarted_payment
    redirect_to submitted_order_path(@order), alert: "Payment could not be started: #{e.message}"
  end

  private

  def prepare_friends_prompt
    return if @order.persisted? && !@order.editable?
    return if request.headers["Purpose"] == "prefetch" || request.headers["X-Sec-Purpose"].to_s.include?("prefetch") || request.headers["Sec-Purpose"].to_s.include?("prefetch")

    suppressed_for_user = session.delete(:friends_prompt_suppressed_for_user_id)
    direct_form_return_for_user = session.delete(:friends_prompt_direct_form_return_for_user_id)
    return if suppressed_for_user == current_user.id || flash[:friends_prompt_dismissed]
    return if direct_form_return_for_user == current_user.id && returning_directly_from_friends_form?
    return unless FriendsProgram.enabled? && !current_user.friends_prompt_opted_out?

    @friends_prompt = true
    return unless @order.persisted?

    participants = Participant.joins(participant_tickets: :product).where(products: { order_id: @order.id }).distinct.to_a
    eligible = participants.select do |participant|
      FriendsProgram::TIERS.keys.any? { |tier| FriendMembership.new(participant: participant, tier: tier).purchase_error.nil? }
    end
    @friends_prompt_participant = eligible.first if eligible.one?
  end

  def returning_directly_from_friends_form?
    return false if request.referer.blank?

    referrer = URI.parse(request.referer)
    return false unless referrer.host == request.host && referrer.port == request.port && referrer.scheme == request.protocol.delete_suffix("://")

    [new_membership_order_path, new_donation_order_path, create_membership_order_path, create_donation_order_path].include?(referrer.path)
  rescue URI::InvalidURIError
    false
  end

  def draft_benefits_versions
    return {} unless @order.persisted? && @order.draft?

    @order.membership_benefits_versions
  end

  def confirmed_benefits_versions
    versions = params[:confirmed_benefits_versions]
    return {} if versions.nil?
    return unless versions.is_a?(ActionController::Parameters)

    versions.to_unsafe_h
  end

  def ticket_products?
    @order.products.where(productable_type: ParticipantTicket.polymorphic_name).exists?
  end

  def simulate_order_payment!
    payment = @order.payments.pending_or_open.order(created_at: :desc, id: :desc).first
    unless payment
      @order.with_lock do
        OrderRepricingService.call(order: @order, date: Date.current)
        payment = Payment.create!(order: @order, amount_cents: @order.total_cents,
          description: order_description, status: "open")
      end
    end
    payment.simulate_mollie_status!(params[:simulate_status]) unless payment.paid?
    redirect_to success_payments_path(token: payment.return_token)
  end

  def simulate_mollie_payment?
    mollie_simulation_enabled? && params[:simulate_status].in?(Payment::STATUSES)
  end

  def mollie_simulation_enabled?
    Rails.application.config.x.payments.simulate_mollie && (Rails.env.development? || Rails.env.test?)
  end

  def start_checkout
    @order.with_lock do
      if @order.closed?
        next redirect_to submitted_order_path(@order), notice: "This Order is closed."
      end

      if @order.payment_action == :pending
        next redirect_to(@order.draft? ? order_path : submitted_order_path(@order), notice: "Your payment is already being processed.")
      end

      payment = @order.payments.pending_or_open.order(created_at: :desc, id: :desc).first
      unless payment
        OrderRepricingService.call(order: @order, date: Date.current)
        payment = Payment.create!(order: @order, amount_cents: @order.total_cents,
          description: order_description, status: "open")
        @created_payment_attempt = payment
      end

      @checkout_payment = payment
      checkout_url = payment.resume_mollie_checkout!

      if payment.paid?
        next redirect_to submitted_order_path(@order), notice: "This order has already been paid."
      end

      if checkout_url.blank?
        if payment.mollie_payment_id.present?
          message = if payment.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES)
            "Your payment is being processed or its checkout link is unavailable. Please check your Order again later."
          else
            "Your previous payment is no longer open. Please review the Order total before trying again."
          end
          next redirect_to(@order.draft? ? order_path : submitted_order_path(@order), notice: message)
        end

        unless @created_payment_attempt&.id == payment.id
          next redirect_to(order_path, alert: "The payment could not be confirmed. Please contact the organizers before trying again.")
        end

        checkout_url = payment.start_mollie_checkout!(
          redirect_url: success_payments_url(token: payment.return_token),
          webhook_url: webhook_payments_url
        )
        if checkout_url.blank?
          next redirect_to(order_path, alert: "The checkout link is unavailable. Your basket remains locked while the payment is checked; please contact the organizers.")
        end
      end
      redirect_to checkout_url, allow_other_host: true
    rescue Mollie::Exception
      destination = @order.draft? ? order_path : submitted_order_path(@order)
      redirect_to destination, alert: "Payment could not be confirmed. Your basket is locked while the payment is checked; please contact the organizers."
    end
  end

  def discard_unstarted_payment
    # A provider timeout can occur after Mollie accepted the request. Keep the
    # attempt locked for reconciliation instead of risking a second checkout.
  end

  def set_basket_order
    unless request.headers["Purpose"] == "prefetch" || request.headers["X-Sec-Purpose"].to_s.include?("prefetch") || request.headers["Sec-Purpose"].to_s.include?("prefetch")
      DeferredParticipantTickets.call(current_user)
    end
    @order = current_user.orders.drafts.first || current_user.orders.build(status: "draft")
  end

  def set_draft_order
    @order = current_user.orders.drafts.first!
  end

  def set_submitted_order
    @order = current_user.orders.history.find(params[:id])
  end

  def active_payment?
    @order.payments.pending_or_open.exists?
  end

  def reprice_orders_for_display(orders)
    last_payment_amounts = {}
    orders.each do |order|
      payments = order.payments.to_a
      next if order.cancelled? || payments.any?(&:paid?) ||
        payments.any? { |payment| payment.status.in?(%w[open pending authorized]) }

      last_payment = payments.max_by { |payment| [payment.created_at, payment.id] }

      OrderRepricingService.call(order:, date: Date.current)
      order.association(:products).reset
      order.association(:payments).reset
      last_payment_amounts[order.id] = last_payment.amount_cents if last_payment
    end

    preload_order_display_associations(orders)
    orders.filter_map { |order| order.id if last_payment_amounts[order.id] && last_payment_amounts[order.id] != order.display_total_cents }
  end

  def preload_order_display_associations(orders)
    ActiveRecord::Associations::Preloader.new(records: orders, associations: [:payments, :products]).call
    products = orders.flat_map { |order| order.products.to_a }
    ActiveRecord::Associations::Preloader.new(records: products, associations: :productable).call

    participant_items = products.filter_map do |product|
      product.productable if product.productable.is_a?(ParticipantTicket) || product.productable.is_a?(Donation) || product.productable.is_a?(FriendMembership)
    end
    ActiveRecord::Associations::Preloader.new(records: participant_items, associations: :participant).call if participant_items.any?
  end

  def create_payment_for_order!
    return if @order.closed? || active_payment?

    @created_payment_attempt = Payment.create!(order: @order, amount_cents: @order.total_cents, description: order_description, status: "open")
  end

  def order_description
    names = @order.products.includes(:productable).map do |product|
      case product.productable
      when ParticipantTicket then participant_pass_description(product.productable)
      when HostelBooking then product.productable.description
      when Donation, FriendMembership then product.productable.description
      end
    end
    names.compact.join(", ")
  end

  def participant_pass_description(ticket)
    participant = ticket.participant
    "EGC 2027 pass for #{participant.first_name} #{participant.last_name}"
  end
end
