# Converts only records matching the original one-product migration's fingerprint.
class LegacyOrderConversion
  # Commit 6d632a1 introduced the Order migration on main.
  CUTOFF = Time.utc(2026, 11, 8, 16, 46, 25).freeze

  def initialize(apply: false, output: $stdout)
    @apply, @output = apply, output
  end

  def call
    totals = { users: 0, orders: 0, products: 0 }
    Order.submitted.where("created_at < ?", CUTOFF).distinct.order(:user_id).pluck(:user_id).each do |user_id|
      User.transaction do
        user = User.lock.find(user_id)
        orders = user.orders.submitted.where("created_at < ?", CUTOFF).order(:created_at, :id).lock.to_a
        draft = user.orders.drafts.lock.first
        if draft && (draft.cancelled? || draft.payments.exists?)
          @output.puts("Skip user #{user.id}: existing draft has cancellation or payment history")
          next
        end
        candidates = orders.select do |order|
          reason = exclusion_reason(order)
          @output.puts("Skip order #{order.id}: #{reason}") if reason
          reason.nil?
        end
        next if candidates.empty?

        # Load polymorphic items separately: HostelBooking has no participant association.
        all_products = draft ? draft.products.includes(:productable).to_a : []
        unless all_products.all? { |p| owner_id(p) == user.id }
          @output.puts("Skip user #{user.id}: existing draft has inconsistent ownership")
          next
        end
        participant_ids = all_products.filter_map { |p| p.productable.participant_id if p.productable.is_a?(ParticipantTicket) }
        if participant_ids.uniq.size != participant_ids.size
          @output.puts("Skip user #{user.id}: duplicate tickets in existing draft")
          next
        end
        duplicate_ids = candidates.filter_map { |o| i = o.products.first.productable; i.participant_id if i.is_a?(ParticipantTicket) }.tally.select { |_, count| count > 1 }.keys
        candidates = candidates.select do |order|
          ticket = order.products.first.productable
          next true unless ticket.is_a?(ParticipantTicket)
          if duplicate_ids.include?(ticket.participant_id) || participant_ids.include?(ticket.participant_id) || competing_ticket?(ticket, candidates, draft)
            @output.puts("Skip order #{order.id}: participant has another active ticket")
            false
          else
            participant_ids << ticket.participant_id
            true
          end
        end
        next if candidates.empty?
        target = draft || candidates.first
        sources = candidates.reject { |order| order.id == target.id }
        action = draft ? "reuse draft Order #{target.id}" : "convert Order #{target.id} to draft"
        @output.puts("User #{user.id}: #{action}; merge source Orders: #{sources.map(&:id).join(', ').presence || 'none'}; legacy products: #{candidates.size}")
        if @apply
          # Bypass lifecycle guards only after the checks above, under the user/order locks.
          target.update_columns(status: "draft", updated_at: Time.current) unless draft
          sources.each do |source|
            source.products.update_all(order_id: target.id, updated_at: Time.current)
            source.delete
          end
        end
        totals[:users] += 1
        totals[:orders] += candidates.size
        totals[:products] += candidates.size
      end
    rescue StandardError => e
      @output.puts("ERROR user #{user_id}: #{e.class}: #{e.message} (rolled back)")
      raise
    end
    @output.puts("#{@apply ? 'Applied' : 'Dry run'}: #{totals.map { |key, value| "#{key}=#{value}" }.join(' ')}")
    totals
  end

  private

  def exclusion_reason(order)
    return "cancelled" if order.cancelled?
    return "payment history" if order.payments.exists?
    products = order.products.includes(:productable).to_a
    return "expected exactly one original product" unless products.one?
    product = products.first
    return "legacy hostel bookings were submitted with commitment to pay" if product.productable_type == "HostelBooking"
    item = product.productable
    return "missing or inconsistent item/owner" unless item && owner_id(product) == order.user_id
    return "timestamps do not match original migration" unless product.created_at == order.created_at && item.created_at == order.created_at
    return "invalid price" unless product.price_cents.to_i.positive?
    if item.is_a?(ParticipantTicket)
      participant = item.participant
      return "participant #{participant.id} is a #{participant.participant_type}; only players can have draft tickets" unless participant.player?
      return "participant ticket #{item.id} has been invalidated" if item.invalidated_at.present?
      return "participant #{participant.id} cannot purchase a ticket because of a paid ticket or active payment" unless participant.can_purchase_ticket?
      return "registration timestamp differs" unless item.participant.created_at == order.created_at
    end
    versions = PaperTrail::Version.where(order_id: order.id).or(PaperTrail::Version.where(item_type: "Order", item_id: order.id)).or(PaperTrail::Version.where(item_type: "Product", item_id: product.id))
    return "audit history requires review" if versions.exists? || PaperTrail::Version.exists?(item_type: product.productable_type, item_id: product.productable_id)
    nil
  end

  def owner_id(product)
    case product.productable
    when ParticipantTicket then product.productable.participant&.user_id
    when HostelBooking then product.productable.user_id
    end
  end

  def competing_ticket?(ticket, candidates, draft)
    ignored = candidates.map(&:id)
    ignored << draft.id if draft
    ParticipantTicket.joins(product: :order).where(participant_id: ticket.participant_id, invalidated_at: nil)
      .where(orders: { cancelled_at: nil }).where.not(orders: { id: ignored }).exists?
  end
end
