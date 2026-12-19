class HistoricalOrderCorrectionRunner
  class UnsafeRestoration < StandardError; end

  def initialize(apply: false, output: $stdout)
    @apply, @output = apply, output
    @classifier = HistoricalOrderCorrectionPreview.new(output: output)
  end

  def call
    @totals = Hash.new(0)
    @before_statuses = Hash.new(0)
    @after_statuses = Hash.new(0)
    overall_statuses = Hash.new(0)
    OrderCorrectionLock.with_advisory_lock do
      raise "The Order correction lock must be enabled before applying" if @apply && !OrderCorrectionLock.enabled?

      Participant.includes(:user, participant_tickets: { product: { order: [:payments, :products] } }).find_each do |participant|
        overall_statuses[participant.status] += 1
      end
      user_ids = Order.submitted.distinct.order(:user_id).pluck(:user_id)
      user_ids.each { |user_id| correct_user(user_id) }
    end
    @output.puts("Summary: #{@totals.sort_by { |key, _| key.to_s }.map { |key, count| "#{key}=#{count}" }.join(', ')}")
    @output.puts("Affected Participant statuses before: #{format_counts(@before_statuses)}")
    @output.puts("Affected Participant statuses after: #{format_counts(@after_statuses)}")
    @output.puts("All Participant statuses before: #{format_counts(overall_statuses)}")
    @before_statuses.each { |status, count| overall_statuses[status] -= count }
    @after_statuses.each { |status, count| overall_statuses[status] += count }
    @output.puts("All Participant statuses after: #{format_counts(overall_statuses)}")
  end

  private

  def correct_user(user_id)
    User.transaction(requires_new: true) do
      user = User.lock.find(user_id)
      orders = user.orders.submitted.order(:id).lock.includes(payments: [:refunds, :chargebacks], products: :productable).to_a
      reasons = orders.to_h { |order| [order.id, @classifier.classification(order)] }
      reasons.each do |order_id, reason|
        @output.puts("Skip Order #{order_id}, User #{user.id}: #{reason}") if reason
      end
      candidates = orders.select { |order| reasons[order.id].nil? }
      next if candidates.empty?
      conflicts = orders.reject { |order| reasons[order.id].nil? || reasons[order.id].in?(["already canceled", "successful payment"]) }
      if conflicts.any?
        @output.puts("Skip User #{user.id}: unresolved Orders #{conflicts.map(&:id).join(', ')}")
        next
      end

      draft = user.orders.drafts.lock.first
      if draft && !draft.editable?
        @output.puts("Skip User #{user.id}: draft #{draft.id} is locked")
        next
      end
      full = candidates.one? && (!draft || !draft.products.where.not(productable_type: "ParticipantTicket").exists?)
      reason = if candidates.many?
        "multiple eligible historical Orders"
      elsif !full
        "existing draft contains non-Ticket Products"
      end
      participants = candidates.flat_map { |order| order.products.filter_map { |product| product.productable.participant if product.productable.is_a?(ParticipantTicket) } }.uniq(&:id)
      before = participants.map { |participant| [participant.id, participant.status] }.to_h
      corrections = candidates.to_h do |order|
        order.cancel_historical_unpaid!
        [order.id, HistoricalOrderCorrection.create!(order: order, restoration_mode: full ? "full" : "ticket_only")]
      end

      tickets = []
      other_products = []
      candidates.each do |order|
        order.products.includes(:productable).each do |product|
          if product.productable.is_a?(ParticipantTicket)
            tickets << restore_ticket(user, product, corrections.fetch(order.id))
          else
            other_products << [product, corrections.fetch(order.id)]
          end
        end
      end

      failure = nil
      if full
        ActiveRecord::Base.transaction(requires_new: true) do
          begin
            other_products.each { |product, correction| restore_other(user, product, correction) }
          rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, UnsafeRestoration, ArgumentError => error
            failure = error.message
            raise ActiveRecord::Rollback
          end
        end
      end
      if !full || failure
        reason = "non-Ticket restoration failed: #{failure}" if failure
        corrections.each_value do |correction|
          correction.association(:historical_order_correction_items).reset if failure
          correction.update!(restoration_mode: "ticket_only")
        end
        other_products.each do |product, correction|
          correction.historical_order_correction_items.create!(original_product: product, outcome: "admin_review")
        end
      end
      notice = HistoricalOrderCorrectionNotice.find_or_initialize_by(user: user)
      notice.ticket_only ||= !full || failure.present?
      notice.dismissed_at = nil
      notice.save!
      @totals[:users] += 1
      @totals[:orders] += candidates.size
      @totals[full && !failure ? :full_restoration_users : :ticket_only_users] += 1
      @totals[:participants] += participants.size
      before.each_value { |status| @before_statuses[status] += 1 }
      participants.each { |participant| @after_statuses[participant.reload.status] += 1 }
      order_label = candidates.one? ? "Order" : "Orders"
      ticket_ids = tickets.compact.join(", ").presence || "none"
      @output.puts("#{@apply ? 'Corrected' : 'Would correct'} User #{user.id}, #{order_label} #{candidates.map(&:id).join(', ')}, " \
        "draft #{draft&.id || 'none'}, mode #{full && !failure ? 'full' : 'ticket_only'}, tickets #{ticket_ids}#{reason ? "; review: #{reason}" : ''}")
      corrections.each_value do |correction|
        correction.historical_order_correction_items.includes(:original_product, :replacement_product).each do |item|
          original = item.original_product
          @totals["#{original.productable_type}_#{item.outcome}"] += 1
          @output.puts("  Order #{correction.order_id}, #{original.productable_type} product #{original.id}: #{item.outcome}" \
            "#{item.replacement_product_id ? "; replacement product #{item.replacement_product_id}" : ''}")
        end
      end
      raise ActiveRecord::Rollback unless @apply
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::RecordNotUnique, UnsafeRestoration => error
    @output.puts("Skip User #{user_id}: #{error.class}: #{error.message}")
  end

  def format_counts(counts)
    counts.sort.map { |status, count| "#{status}=#{count}" }.join(", ")
  end

  def restore_ticket(user, product, correction)
    old_ticket = product.productable
    participant = old_ticket.participant
    outcome = if participant.user_id != user.id
      raise UnsafeRestoration, "Ticket product #{product.id} has a different owner"
    elsif participant.visitor?
      "excluded_visitor"
    elsif participant.admin_status == "canceled"
      "excluded_admin_canceled"
    elsif old_ticket.invalidated_at.present?
      "excluded_invalidated"
    elsif participant.valid_admission?
      "already_paid"
    elsif (existing = participant.draft_ticket)
      raise UnsafeRestoration, "Existing draft ticket #{existing.id} is invalid" if existing.invalidated_at.present?
      "existing"
    elsif !participant.can_purchase_ticket?
      raise UnsafeRestoration, "Participant #{participant.id} cannot purchase a ticket"
    else
      existing = user.draft_order!.add_participant_ticket!(participant)
      "created"
    end
    correction.historical_order_correction_items.create!(original_product: product, replacement_product: existing&.product, outcome: outcome)
    existing&.id
  end

  def restore_other(user, product, correction)
    item = product.productable
    raise UnsafeRestoration, "Product #{product.id} is missing" unless item

    replacement = case item
    when HostelBooking
      raise UnsafeRestoration, "Hostel booking #{item.id} has a different owner" unless item.user_id == user.id
      conflicts = user.hostel_bookings.joins(product: :order).where(orders: { cancelled_at: nil }).where.not(orders: { status: "canceled" })
        .where("hostel_bookings.arrival_date < ? AND hostel_bookings.departure_date > ?", item.departure_date, item.arrival_date)
      conflicts = conflicts.includes(product: { order: :payments }).order(:id).to_a
      if conflicts.any?
        details = conflicting_hostel_bookings(conflicts, correction)
        raise UnsafeRestoration, "Hostel booking #{item.id} (#{hostel_dates(item)}) overlaps #{details}"
      end
      attributes = item.attributes.slice("arrival_date", "departure_date", "breakfasts", *HostelBooking::ROOM_TYPES)
      user.hostel_bookings.create!(attributes).product
    when Donation
      raise UnsafeRestoration, "Donation #{item.id} has a different owner" unless item.participant.user_id == user.id
      FriendsPurchaseService.add_donation!(order: user.draft_order!, participant: item.participant, amount_cents: product.price_cents,
        actor: user, show_in_sponsor_list: item.show_in_sponsor_list)
    when FriendMembership
      raise UnsafeRestoration, "Membership #{item.id} has a different owner" unless item.participant.user_id == user.id
      FriendsPurchaseService.add_membership!(order: user.draft_order!, participant: item.participant, tier: item.tier,
        actor: user, show_badge: item.show_badge, show_in_sponsor_list: item.show_in_sponsor_list)
    else
      raise UnsafeRestoration, "Product #{product.id} has unsupported type #{product.productable_type}"
    end
    correction.historical_order_correction_items.create!(original_product: product, replacement_product: replacement, outcome: "created")
  end

  def conflicting_hostel_bookings(bookings, correction)
    originals = correction.historical_order_correction_items.includes(original_product: :productable)
      .where(replacement_product_id: bookings.map { |booking| booking.product.id }).index_by(&:replacement_product_id)
    bookings.map do |booking|
      if (original = originals[booking.product.id])
        historical_booking = original.original_product.productable
        "Hostel booking #{historical_booking.id} (#{hostel_dates(historical_booking)}; same historical Order #{correction.order_id})"
      else
        order = booking.order
        statuses = order.payments.map(&:status).uniq.join(", ").presence || "none"
        "Hostel booking #{booking.id} (#{hostel_dates(booking)}; Order #{order.id}, #{order.status}; payment statuses: #{statuses})"
      end
    end.join("; ")
  end

  def hostel_dates(booking)
    "#{booking.arrival_date.strftime('%d/%m/%Y')}–#{booking.departure_date.strftime('%d/%m/%Y')}"
  end
end
