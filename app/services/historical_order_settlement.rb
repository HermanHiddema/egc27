class HistoricalOrderSettlement
  class Conflict < StandardError; end

  def initialize(order)
    @order = order
  end

  def conflicting_draft_products
    draft = @order.user.orders.drafts.first
    return [] unless draft

    originals = @order.products.includes(:productable).to_a
    restored_ids = HistoricalOrderCorrectionItem.joins(:historical_order_correction)
      .where(historical_order_corrections: { order_id: @order.id }).where.not(replacement_product_id: nil).pluck(:replacement_product_id)
    draft.products.includes(:productable).select do |product|
      restored_ids.include?(product.id) || originals.any? { |original| conflicting_items?(original.productable, product.productable) }
    end
  end

  def settle!(attributes:, confirmed_product_ids:, confirmed_total_cents:)
    raise Conflict, "A reason or reference is required." if attributes[:reference].blank?
    raise Conflict, "Confirm the complete Order amount." unless confirmed_total_cents.to_s == @order.total_cents.to_s

    @order.user.with_lock do
      @order.with_lock do
        raise Conflict, "This Order cannot be restored." unless @order.cancelled? && HistoricalOrderCorrection.exists?(order_id: @order.id)
        raise Conflict, "The Order has an active, paid, or unresolved payment." if @order.payments.any? { |p| p.paid? || p.reconciliation_required? || p.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES) }
        verify_provider_status!
        draft = @order.user.orders.drafts.first
        if draft
          draft.with_lock do
            raise Conflict, "The shopping basket has a payment underway." unless draft.editable?
            settle_with_draft!(draft, attributes, confirmed_product_ids, confirmed_total_cents)
          end
        else
          settle_with_draft!(nil, attributes, confirmed_product_ids, confirmed_total_cents)
        end
      end
    end
  end

  private

  def settle_with_draft!(draft, attributes, confirmed_product_ids, confirmed_total_cents)
    raise Conflict, "The Order total changed." unless confirmed_total_cents.to_s == @order.total_cents.to_s
    conflicts = conflicting_draft_products
    raise Conflict, "Basket conflicts changed; review them again." unless conflicts.map(&:id).sort == Array(confirmed_product_ids).map(&:to_i).sort

    validate_other_entitlements!
    conflicts.each { |product| draft.remove_basket_product!(product.id) }
    @order.restore_historical_for_manual_payment!
    @order.payments.create!(attributes.merge(amount_cents: @order.total_cents, provider: "manual", status: "paid", mollie_payment_id: nil))
  end

  def verify_provider_status!
    classifier = HistoricalOrderCorrectionPreview.new
    @order.payments.each do |payment|
      raise Conflict, "An old payment needs manual reconciliation." unless payment.provider == "mollie" && payment.mollie_payment_id.present?
      reason = classifier.provider_status_problem(payment)
      raise Conflict, "An old payment needs reconciliation: #{reason}." if reason
    end
  end

  def validate_other_entitlements!
    products = @order.products.includes(:productable).to_a
    items = products.map(&:productable)
    items.each_with_index do |item, index|
      if items.drop(index + 1).any? { |other| conflicting_items?(item, other) }
        raise Conflict, "The original Order contains conflicting entitlements and needs manual reconciliation."
      end
    end
    products.each do |product|
      item = product.productable
      case item
      when ParticipantTicket
        raise Conflict, "A historical ticket belongs to a different user." unless item.participant.user_id == @order.user_id
        raise Conflict, "A historical ticket is no longer eligible for admission." if item.participant.visitor? || item.participant.admin_status == "canceled"
        raise Conflict, "A historical ticket has been invalidated." if item.invalidated_at.present?
        raise Conflict, "Participant #{item.participant_id} already has a paid ticket." if item.participant.valid_admission?
      when HostelBooking
        raise Conflict, "A historical hostel booking belongs to a different user." unless item.user_id == @order.user_id
        raise Conflict, "A historical hostel booking is no longer valid." unless item.valid?
        existing = @order.user.hostel_bookings.left_joins(product: { order: :payments })
          .where(orders: { cancelled_at: nil })
          .where.not(orders: { status: "canceled" }).where.not(id: item.id)
          .where("orders.status = ? OR payments.status IN (?)", "submitted", %w[paid open pending authorized])
          .where("hostel_bookings.arrival_date < ? AND hostel_bookings.departure_date > ?", item.departure_date, item.arrival_date)
        raise Conflict, "A conflicting hostel booking is paid or has a payment underway." if existing.exists?
      when FriendMembership
        raise Conflict, "A historical membership belongs to a different user." unless item.participant.user_id == @order.user_id
        active = FriendBenefits.new(item.participant).active_membership
        if active && FriendsProgram::TIERS.keys.index(active.tier) >= FriendsProgram::TIERS.keys.index(item.tier)
          raise Conflict, "A conflicting Friends membership is already paid."
        end
      when Donation
        raise Conflict, "A historical donation belongs to a different user." unless item.participant.user_id == @order.user_id
      else
        raise Conflict, "An original product is missing or unsupported."
      end
    end
  end

  def conflicting_items?(original, candidate)
    case original
    when ParticipantTicket
      candidate.is_a?(ParticipantTicket) && candidate.participant_id == original.participant_id
    when FriendMembership
      candidate.is_a?(FriendMembership) && candidate.participant_id == original.participant_id
    when HostelBooking
      candidate.is_a?(HostelBooking) && candidate.arrival_date < original.departure_date && candidate.departure_date > original.arrival_date
    else
      false
    end
  end
end
