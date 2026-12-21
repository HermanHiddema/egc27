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
    @output.puts("Summary: Canceled orders: #{@totals[:orders]}#{' (dry run)' unless @apply}")
    @output.puts("  Converted to draft: #{@totals[:converted_orders]}")
    @output.puts("  Fully restored: #{@totals[:fully_restored_orders]}")
    @output.puts("  Admin review required: #{@totals[:admin_review_orders]}")
    if @totals[:not_fully_restored_orders].positive?
      @output.puts("  Not fully restored (no Admin review): #{@totals[:not_fully_restored_orders]}")
    end
    @output.puts("  Replacement Tickets: #{@totals['ParticipantTicket_created']}")
    @output.puts("  Replacement HostelBookings: #{@totals['HostelBooking_created']}")
    @output.puts("  Replacement Donations: #{@totals['Donation_created']}")
    @output.puts("  Replacement Memberships: #{@totals['FriendMembership_created']}")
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
        unresolved_label = conflicts.one? ? "Order" : "Orders"
        eligible_label = candidates.one? ? "Order" : "Orders"
        @output.puts("Summary for User #{user.id}: unresolved #{unresolved_label} #{conflicts.map(&:id).join(', ')}; " \
          "correction deferred for otherwise eligible #{eligible_label} #{candidates.map(&:id).join(', ')}.")
        next
      end

      draft = user.orders.drafts.lock.first
      if draft && !draft.editable?
        @output.puts("Skip User #{user.id}: draft #{draft.id} is locked")
        next
      end
      if orders.one? && candidates.one? && (!draft || (draft.products.empty? && draft.payments.empty?)) && direct_conversion_safe?(user, candidates.first)
        convert_to_draft(user, candidates.first, draft)
        raise ActiveRecord::Rollback unless @apply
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

      other_products = []
      candidates.each do |order|
        order.products.includes(:productable).each do |product|
          if product.productable.is_a?(ParticipantTicket)
            restore_ticket(user, product, corrections.fetch(order.id))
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
      after = participants.map { |participant| participant.reload.status }
      user_totals = Hash.new(0)
      user_totals[:orders] = candidates.size
      destination = user.orders.drafts.first
      created_product_ids = HistoricalOrderCorrectionItem.where(historical_order_correction_id: corrections.values.map(&:id), outcome: "created").pluck(:replacement_product_id)
      draft_reported = false
      candidates.each do |order|
        items = corrections.fetch(order.id).historical_order_correction_items.includes(:original_product, :replacement_product).to_a
        items.each { |item| user_totals["#{item.original_product.productable_type}_#{item.outcome}"] += 1 }
        summary_category = if reason
          :admin_review_orders
        elsif items.any? && items.all? { |item| item.outcome.in?(%w[created existing]) }
          :fully_restored_orders
        else
          :not_fully_restored_orders
        end
        user_totals[summary_category] += 1
        @output.puts("#{@apply ? 'Corrected' : 'Will cancel'} Order #{order.id}, User #{user.id}: " \
          "containing #{product_descriptions(order.products)}.")
        created = items.select { |item| item.outcome == "created" }.map(&:replacement_product)
        if created.any?
          creating = draft.nil? && !draft_reported
          @output.puts("  #{replacement_description(destination, created, creating: creating, temporary_draft: draft.nil?)}")
          draft_reported = true
        else
          @output.puts("  #{@apply ? 'No replacements added' : 'No replacements will be added'} from Order #{order.id}.")
        end
        existing = items.select { |item| item.outcome == "existing" }.map(&:replacement_product).uniq
        if existing.any?
          draft_note = " (temporary dry-run ID)" if draft.nil? && !@apply
          ticket_note = existing.any? { |product| product.id.in?(created_product_ids) } && !@apply ? "; includes temporary dry-run IDs" : ""
          @output.puts("  Already in draft Order #{destination.id}#{draft_note}: #{product_descriptions(existing)} (retained#{ticket_note}).")
        end
        items.select { |item| item.outcome.in?(%w[excluded_visitor excluded_admin_canceled excluded_invalidated already_paid]) }.each do |item|
          @output.puts("  Not recreated: #{product_descriptions([item.original_product])} (#{ticket_exclusion_reason(item.outcome)}).")
        end
        review = items.select { |item| item.outcome == "admin_review" }.map(&:original_product)
        if reason
          detail = review.any? ? "not recreated: #{product_descriptions(review)}; " : ""
          @output.puts("  Admin review required for Order #{order.id}: #{detail}#{reason}.")
        end
      end
      user_totals.each { |key, count| @totals[key] += count }
      before.each_value { |status| @before_statuses[status] += 1 }
      after.each { |status| @after_statuses[status] += 1 }
      raise ActiveRecord::Rollback unless @apply
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordNotUnique, UnsafeRestoration => error
    @output.puts("Skip User #{user_id}: #{error.class}: #{error.message}")
  end

  def format_counts(counts)
    counts.sort.map { |status, count| "#{status}=#{count}" }.join(", ")
  end

  def direct_conversion_safe?(user, order)
    return false if order.products.empty? || order.friends_products_blocked? || order.payments.exists?

    tickets = []
    bookings = []
    memberships = []
    order.products.each do |product|
      item = product.productable
      return false unless item && product.valid?

      case item
      when ParticipantTicket
        participant = item.participant
        return false unless participant && participant.user_id == user.id && participant.player? && participant.admin_status != "canceled" &&
          item.invalidated_at.nil? && !participant.valid_admission? && participant.can_purchase_ticket?
        return false if tickets.include?(participant.id)
        tickets << participant.id
      when HostelBooking
        return false unless item.user_id == user.id && item.valid?
        return false if bookings.any? { |other| other.arrival_date < item.departure_date && item.arrival_date < other.departure_date }
        return false if user.hostel_bookings.joins(product: :order).where(orders: { cancelled_at: nil }).where.not(orders: { status: "canceled" })
          .where.not(id: item.id).where("hostel_bookings.arrival_date < ? AND hostel_bookings.departure_date > ?", item.departure_date, item.arrival_date).exists?
        bookings << item
      when Donation
        return false unless item.participant&.user_id == user.id && item.valid?
      when FriendMembership
        return false unless item.participant&.user_id == user.id && item.valid? && item.purchase_error.nil?
        return false if memberships.include?(item.participant_id)
        memberships << item.participant_id
      else
        return false
      end
    end
    true
  end

  def convert_to_draft(user, order, empty_draft)
    participants = order.products.filter_map { |product| product.productable.participant if product.productable.is_a?(ParticipantTicket) }.uniq(&:id)
    before = participants.map(&:status)
    empty_draft&.destroy!
    order.return_historical_to_draft!
    notice = HistoricalOrderCorrectionNotice.find_or_initialize_by(user: user)
    notice.dismissed_at = nil
    notice.save!
    @output.puts("#{@apply ? 'Converted' : 'Will convert'} Order #{order.id}, User #{user.id} to draft, containing #{product_descriptions(order.products)}.")
    @totals[:converted_orders] += 1
    before.each { |status| @before_statuses[status] += 1 }
    participants.each { |participant| @after_statuses[participant.reload.status] += 1 }
  end

  def product_descriptions(products)
    groups = products.group_by(&:productable_type)
    labels = { "ParticipantTicket" => "Ticket", "HostelBooking" => "HostelBooking", "Donation" => "Donation", "FriendMembership" => "Membership" }
    descriptions = labels.filter_map do |type, label|
      products = groups.delete(type)
      next if products.blank?

      "#{products.one? ? label : label.pluralize} #{products.map(&:productable_id).join(', ')}"
    end
    groups.each { |type, products| descriptions << "#{type} #{products.map(&:productable_id).join(', ')}" }
    descriptions.presence&.join(", ") || "no products"
  end

  def replacement_description(destination, products, creating:, temporary_draft:)
    action = if creating
      @apply ? "Created" : "Will create"
    else
      @apply ? "Added to" : "Will add to"
    end
    draft_note = " (temporary dry-run ID)" if temporary_draft && !@apply
    item_note = " (replacement IDs are temporary in dry run)" unless @apply
    "#{action} draft Order #{destination.id}#{draft_note}, containing replacement #{product_descriptions(products)}#{item_note}."
  end

  def ticket_exclusion_reason(outcome)
    { "excluded_visitor" => "participant is a Visitor", "excluded_admin_canceled" => "registration canceled by an Admin",
      "excluded_invalidated" => "ticket was invalidated", "already_paid" => "participant already has a valid paid ticket" }.fetch(outcome)
  end

  def restore_ticket(user, product, correction)
    old_ticket = product.productable
    participant = old_ticket.participant
    outcome = if participant.user_id != user.id
      raise UnsafeRestoration, "Ticket #{old_ticket.id} has a different owner"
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
    raise UnsafeRestoration, "#{product.productable_type} #{product.productable_id} is missing" unless item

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
      raise UnsafeRestoration, "#{product.productable_type} #{product.productable_id} has an unsupported type"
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
