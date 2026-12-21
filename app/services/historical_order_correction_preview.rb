# Read-only inventory. Classification remains conservative until restoration
# and reconciliation are implemented.
class HistoricalOrderCorrectionPreview
  def initialize(output: $stdout)
    @output = output
  end

  def call
    eligible = []
    counts = Hash.new(0)
    deferred_users = Hash.new { |hash, key| hash[key] = [] }
    Order.submitted.includes(payments: [:refunds, :chargebacks], products: :productable).find_each do |order|
      reason = exclusion_reason(order)
      if reason
        counts[reason] += 1
        unless reason.in?(["already canceled", "successful payment"])
          deferred_users[order.user_id] << "Order #{order.id}: #{reason}"
        end
        @output.puts("Skip Order #{order.id}, User #{order.user_id}: #{reason}")
      else
        eligible << order
        @output.puts("Candidate Order #{order.id}, User #{order.user_id}: #{product_descriptions(order)}")
      end
    end

    eligible.group_by(&:user_id).each do |user_id, orders|
      draft = Order.drafts.find_by(user_id: user_id)
      locked = draft && !draft.editable?
      draft_has_other_products = draft&.products&.where&.not(productable_type: "ParticipantTicket")&.exists?
      strategy = if locked
        "deferred: draft has an active or unresolved payment"
      elsif deferred_users[user_id].any?
        "deferred: #{deferred_users[user_id].join('; ')}"
      elsif orders.many? || draft_has_other_products
        "ticket-only review"
      elsif Order.submitted.where(user_id: user_id).count == 1 && orders.first.payments.empty? && (!draft || (draft.products.empty? && draft.payments.empty?))
        "direct conversion to draft possible; product eligibility must be checked"
      else
        "full restoration requires eligibility and availability checks"
      end
      @output.puts("User #{user_id}, Orders #{orders.map(&:id).join(', ')}, draft #{draft&.id || 'none'}: #{strategy}")
      orders.flat_map { |order| order.products.select { |product| product.productable_type == "ParticipantTicket" } }.each do |product|
        participant = product.productable&.participant
        ticket_reason = if participant.nil?
          "missing participant"
        elsif participant.user_id != user_id
          "owner mismatch"
        elsif participant.visitor?
          "visitor"
        elsif participant.admin_status == "canceled"
          "admin canceled"
        elsif participant.valid_admission?
          "valid paid ticket exists"
        elsif (ticket = participant.draft_ticket)
          "draft ticket #{ticket.id} exists"
        else
          "potential replacement; eligibility must be checked"
        end
        @output.puts("  Ticket #{product.productable_id}: #{ticket_reason}")
      end
    end

    statuses = Participant.includes(:user, participant_tickets: { product: { order: [:payments, :products] } }).each_with_object(Hash.new(0)) do |participant, totals|
      totals[participant.status] += 1
    end
    @output.puts("Preview only: #{eligible.size} candidate Orders for #{eligible.map(&:user_id).uniq.size} Users")
    @output.puts("Excluded: #{counts.sort.map { |reason, count| "#{reason}=#{count}" }.join(', ')}")
    @output.puts("Current Participant statuses: #{statuses.sort.map { |status, count| "#{status}=#{count}" }.join(', ')}")
    eligible.size
  end

  def classification(order)
    exclusion_reason(order)
  end

  def provider_status_problem(payment)
    provider_exclusion_reason(payment)
  end

  private

  def exclusion_reason(order)
    return "already canceled" if order.cancelled?
    return "active or unresolved payment" if order.payments.any? { |payment| payment.reconciliation_required? || payment.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES) }
    return "successful payment" if order.payments.any?(&:paid?)
    return "ambiguous payment or reversal history" if order.payments.any? do |payment|
      payment.provider != "mollie" || payment.settlement_id.present? || payment.amount_refunded_cents != 0 ||
        payment.amount_charged_back_cents != 0 || payment.refunds.any? || payment.chargebacks.any? || payment.order_snapshot.present?
    end
    order.payments.each do |payment|
      return "ambiguous or missing Mollie ID" if payment.mollie_payment_id.blank?

      reason = provider_exclusion_reason(payment)
      return reason if reason
    end

    nil
  end

  def provider_exclusion_reason(payment)
    remote = Mollie::Payment.get(payment.mollie_payment_id)
    return "provider ID mismatch" unless remote.id == payment.mollie_payment_id
    return "provider reports active payment" if remote.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES)
    return "provider reports successful payment" if remote.status == "paid"
    return "provider status is ambiguous" unless remote.status.in?(Payment::UNSUCCESSFUL_STATUSES)
    "provider reports reversal" if [remote.try(:amount_refunded), remote.try(:amount_charged_back)].any? { |amount| reversed_amount?(amount) }
  rescue StandardError
    "provider status could not be verified"
  end

  def reversed_amount?(amount)
    return false if amount.nil?

    value = amount.respond_to?(:value) ? amount.value : amount["value"] || amount[:value]
    raise ArgumentError, "missing amount" if value.blank?
    currency = amount.respond_to?(:currency) ? amount.currency : amount["currency"] || amount[:currency]
    raise ArgumentError, "unexpected currency" if currency.present? && currency != "EUR"

    BigDecimal(value.to_s) != 0
  end

  def product_descriptions(order)
    order.products.map { |product| "#{product.productable_type} #{product.productable_id}" }.join(", ").presence || "no products"
  end
end
