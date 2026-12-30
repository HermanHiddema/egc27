class ProductAdjustmentWorkflow
  class Invalid < StandardError; end

  Preview = Data.define(:type, :effective_date, :reason, :changes, :previous_state, :new_state, :calculation_inputs,
    :refund_cents, :original_price_cents, :sequence)
  HOSTEL_FIELDS = (%w[arrival_date departure_date breakfasts] + HostelBooking::ROOM_TYPES).freeze
  PREVIEW_PURPOSE = :product_adjustment_preview
  STALE_PREVIEW = "This preview is no longer current. Review the adjustment again."

  def self.attendance_options(ticket)
    options = Participant::ATTENDANCE_OPTIONS
    current = options[ticket.attendance_option]
    return [] unless current

    periods = current.select { |_period, included| included }.keys
    options.filter_map do |name, flags|
      proposed = flags.select { |_period, included| included }.keys
      name if proposed.size < periods.size && (proposed - periods).empty?
    end
  end

  def self.change_available?(product)
    item = product.productable
    case item
    when ParticipantTicket then attendance_options(item).any?
    when HostelBooking
      item.nights > 1 || item.breakfasts.positive? || HostelBooking::ROOM_TYPES.sum { |key| item[key] } > 1
    else false
    end
  end

  def self.current_properties(product)
    item = product.productable
    case item
    when ParticipantTicket
      { "participant_id" => item.participant_id, "attendance_option" => item.attendance_option, "age_group" => item.participant.age_group }
    when HostelBooking then item.attributes.slice("user_id", *HOSTEL_FIELDS).as_json
    when Donation then item.attributes.slice("participant_id", "show_in_sponsor_list")
    when FriendMembership then item.attributes.slice("participant_id", "tier", "benefits_version", "show_in_sponsor_list", "show_badge")
    end
  end

  def self.eligibility_error(product, adjustments: product.product_adjustments.to_a)
    order = product.order
    return "This Product is already canceled." if product.canceled? || adjustments.any? { |a| a.adjustment_type == "cancellation" && a.status == "applied" }
    return "This Order is canceled." if order.cancelled?
    return "Only paid Products can be adjusted." unless order.submitted? && order.payments.any?(&:paid?)
    return "This Product already has a pending adjustment." if adjustments.any? { |a| a.status == "pending" }
    if order.payments.any? { |payment| payment.reconciliation_required? || payment.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES) }
      return "An Order Payment is unresolved. Manual reconciliation is required."
    end
    if order.fully_reversed_for_admission? || (product.productable.is_a?(ParticipantTicket) && !product.productable.valid_admission?)
      return "This Product no longer has a valid paid entitlement."
    end
    unless adjustments.any?(&:initial_state?)
      "The original purchase snapshot is missing. Manual reconciliation is required."
    end
  end

  def initialize(product:, admin:)
    @product_id = product.id
    @order_id = product.order_id
    @admin = admin
  end

  def preview(type:, effective_date:, reason: nil, changes: {})
    authorize!
    product = Product.find(@product_id)
    evaluate(product, product.product_adjustments.to_a, type:, effective_date:, reason:, changes:)
  end

  def confirmation_for(preview)
    verifier.generate(confirmation_payload(preview), purpose: PREVIEW_PURPOSE, expires_in: 30.minutes)
  end

  def apply!(token, type: nil)
    authorize!
    confirmation = verifier.verified(token, purpose: PREVIEW_PURPOSE) if token.is_a?(String)
    unless confirmation && confirmation.values_at("order_id", "product_id", "admin_id") == [@order_id, @product_id, @admin.id]
      raise Invalid, STALE_PREVIEW
    end
    raise Invalid, STALE_PREVIEW if type && confirmation.dig("preview", "type") != type

    order = Order.find(@order_id)
    order.with_lock(requires_new: true) do
      apply_locked!(order, confirmation)
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => error
    raise Invalid, error.message
  rescue ActiveRecord::RecordNotUnique
    raise Invalid, STALE_PREVIEW
  end

  private

  def apply_locked!(order, confirmation)
    product = order.products.lock.find(@product_id)
    adjustments = product.product_adjustments.to_a
    input = confirmation.fetch("preview").slice("type", "effective_date", "reason", "changes").symbolize_keys
    unless adjustments.last&.sequence == confirmation.dig("preview", "sequence")
      unless product.canceled?
        validate_effective_date!(parse_date(input[:effective_date], "Effective date"), product.applied_adjustments)
      end
      raise Invalid, STALE_PREVIEW
    end

    upgrade_ids = ProductAdjustmentFinancialHistory.upgrade_payment_ids(adjustments.select { |a| a.status == "applied" })
    order_payments = Payment.where(order_id: order.id)
    order_payments.or(Payment.where(id: upgrade_ids)).order(:id).lock.load
    item = product.productable
    item.lock!
    item.participant.lock! if item.is_a?(ParticipantTicket)

    result = evaluate(product, adjustments, **input)
    raise Invalid, STALE_PREVIEW unless confirmation_payload(result) == confirmation

    adjustment = ProductAdjustment.create_next!(product:, admin: @admin, adjustment_type: result.type, status: "applied",
      effective_date: result.effective_date, reason: result.reason, previous_state: result.previous_state,
      new_state: result.new_state, calculation_inputs: result.calculation_inputs, refund_cents: result.refund_cents)
    if result.type == "cancellation"
      product.update!(canceled_at: Time.current)
    elsif item.is_a?(ParticipantTicket)
      item.update!(attendance_option_override: result.changes.fetch("attendance_option"))
    else
      item.update!(result.changes)
    end
    unless Product.where(id: product.id).pick(:price_cents) == result.original_price_cents
      raise Invalid, "The original purchase price changed. Manual reconciliation is required."
    end

    adjustment
  end

  def evaluate(product, adjustments, type:, effective_date:, reason:, changes:)
    eligibility_error = self.class.eligibility_error(product, adjustments:)
    raise Invalid, eligibility_error if eligibility_error
    raise Invalid, "Select a valid adjustment type." unless type.in?(%w[change cancellation])

    effective_date = parse_date(effective_date, "Effective date")
    applied = product.applied_adjustments
    validate_effective_date!(effective_date, applied)
    current = self.class.current_properties(product)
    snapshot = adjustments.find(&:initial_state?).new_state
    purchase = purchase_payment!(product, snapshot)
    original = snapshot.fetch("product_properties") { snapshot.fetch("original_state") }
    verify_entitlement_history!(original, current, applied)
    proposed_changes = normalize_changes(product, type, changes, current, original)
    new_properties = current.merge(proposed_changes)
    history = ProductAdjustmentFinancialHistory.new(product:, adjustments: applied).call(purchase)
    result = ProductAdjustmentCalculator.call(snapshot:, current_state: current,
      new_state: type == "change" ? new_properties : nil, effective_date:,
      **history.slice(:paid_adjustments_cents, :refunded_cents, :reserved_refund_cents))
    raise Invalid, "The proposed change increases the price." if result.additional_charge_cents.positive?

    previous_state = state(current, result.current_value_cents, canceled: false)
    new_state = state(new_properties, result.new_value_cents, canceled: type == "cancellation")
    calculation_inputs = history.merge(pricing_basis: snapshot.fetch("pricing_basis"),
      initial_payment_id: purchase.id, original_price_cents: product.price_cents,
      refund_percentage: result.refund_percentage, remaining_paid_cents: result.remaining_paid_cents,
      reference_difference_cents: result.current_value_cents - result.new_value_cents)
    Preview.new(type:, effective_date:, reason: reason.to_s.strip.presence, changes: proposed_changes,
      previous_state:, new_state:, calculation_inputs:, refund_cents: result.refund_cents,
      original_price_cents: product.price_cents, sequence: adjustments.last.sequence)
  rescue ProductAdjustmentFinancialHistory::Uncertain => error
    raise Invalid, error.message
  rescue ArgumentError, KeyError, TypeError => error
    raise Invalid, "#{error.message.humanize}. Manual reconciliation is required."
  end

  def validate_effective_date!(effective_date, applied_adjustments)
    previous_date = applied_adjustments.last&.effective_date
    return if previous_date.nil? || effective_date >= previous_date

    raise Invalid, "Choose an effective date on or after #{previous_date.strftime('%d/%m/%Y')}, the effective date of the previous adjustment."
  end

  def purchase_payment!(product, snapshot)
    unless snapshot.is_a?(Hash) && snapshot["payment"].is_a?(Hash)
      raise Invalid, "The original purchase snapshot is invalid. Manual reconciliation is required."
    end

    purchase = product.order.payments.find { |payment| payment.id == snapshot.dig("payment", "id") && payment.paid? }
    unless purchase && snapshot.values_at("product_type", "productable_id", "price_cents", "currency") ==
        [product.productable_type, product.productable_id, product.price_cents, "EUR"] &&
        snapshot["pricing_basis"].is_a?(Hash) && snapshot["pricing_basis"].present?
      raise Invalid, "The Product does not match its original purchase. Manual reconciliation is required."
    end

    purchase
  end

  def verify_entitlement_history!(original, current, applied)
    keys = current.keys - %w[show_in_sponsor_list show_badge]
    expected = history_properties!(original, keys)
    applied.each do |adjustment|
      if history_properties!(adjustment.previous_state.fetch("product_properties"), keys) != expected
        raise Invalid, "The adjustment history does not match the previous entitlement. Manual reconciliation is required."
      end
      expected = history_properties!(adjustment.new_state.fetch("product_properties"), keys)
    end
    return if current.slice(*keys) == expected

    raise Invalid, "The current entitlement differs from the purchase and adjustment history. Manual reconciliation is required."
  end

  def history_properties!(properties, keys)
    unless properties.is_a?(Hash) && (keys - properties.keys).empty?
      raise Invalid, "The original or adjusted entitlement is incomplete. Manual reconciliation is required."
    end

    properties.slice(*keys)
  end

  def normalize_changes(product, type, input, current, original)
    changes = input.stringify_keys
    if type == "cancellation"
      raise Invalid, "Cancellation preserves the current booking details." if changes.present?

      return {}
    end

    item = product.productable
    case item
    when ParticipantTicket
      if changes.keys != ["attendance_option"] || !self.class.attendance_options(item).include?(changes["attendance_option"])
        raise Invalid, "Select a shorter attendance period within the current ticket."
      end
      changes
    when HostelBooking then hostel_changes(item, changes, current, original)
    else raise Invalid, "This Product can only be canceled."
    end
  end

  def hostel_changes(booking, changes, current, original)
    raise Invalid, "Only stay dates, room or bed quantities, and breakfasts can change." if (changes.keys - HOSTEL_FIELDS).any?

    normalized = changes.to_h do |field, value|
      if field.in?(%w[arrival_date departure_date])
        [field, parse_date(value, field.humanize).iso8601]
      else
        unless (value.is_a?(Integer) || (value.is_a?(String) && value.match?(/\A\d{1,2}\z/))) && value.to_i.between?(0, 99)
          raise Invalid, "#{field.humanize} must be a whole number between 0 and 99."
        end
        [field, value.to_i]
      end
    end
    proposed = booking.dup
    proposed.assign_attributes(normalized)
    if proposed.arrival_date < booking.arrival_date || proposed.departure_date > booking.departure_date
      raise Invalid, "The new dates must be within the current stay."
    end
    if proposed.arrival_date < Date.iso8601(original.fetch("arrival_date")) ||
        proposed.departure_date > Date.iso8601(original.fetch("departure_date"))
      raise Invalid, "The new dates must be within the originally booked stay."
    end
    if (HostelBooking::ROOM_TYPES + ["breakfasts"]).any? { |field| proposed[field] > booking[field] }
      raise Invalid, "Room, bed, and breakfast quantities can only decrease."
    end
    raise Invalid, proposed.errors.full_messages.to_sentence unless proposed.valid?
    raise Invalid, "Reduce at least one part of the booking." if normalized.all? { |field, value| value == current.fetch(field) }

    normalized
  end

  def parse_date(value, label)
    return value if value.instance_of?(Date)
    return Date.iso8601(value) if value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

    raise Invalid, "#{label} must be a valid date."
  rescue Date::Error
    raise Invalid, "#{label} must be a valid date."
  end

  def state(properties, price, canceled:)
    { "product_properties" => properties, "reference_price_cents" => price, "canceled" => canceled }
  end

  def confirmation_payload(preview)
    { order_id: @order_id, product_id: @product_id, admin_id: @admin.id, preview: preview.to_h }.as_json
  end

  def authorize!
    raise Invalid, "Only Admins can apply Product adjustments." unless @admin&.admin?
  end

  def verifier
    Rails.application.message_verifier(PREVIEW_PURPOSE)
  end
end
