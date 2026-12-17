class DeferredParticipantTickets
  def self.call(user)
    existing_order = user.orders.drafts.first
    return if existing_order && !existing_order.editable?

    participants = user.participants.where(ticket_addition_deferred: true, participant_type: "player", admin_status: nil).order(:id).to_a
      .select(&:can_purchase_ticket?)
    return if participants.empty?

    Order.transaction do
      order = user.draft_order!
      created_order = order.previously_new_record?
      order.with_lock do
        next unless order.editable?

        participants.each do |participant|
          participant.reload
          next unless participant.ticket_addition_deferred? && participant.player? && participant.admin_status.nil? && participant.can_purchase_ticket?

          if participant.draft_ticket
            participant.update_column(:ticket_addition_deferred, false)
            next
          end
          order.add_participant_ticket!(participant)
        end
        order.destroy! if created_order && order.products.empty? && order.payments.empty?
      end
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::RecordNotUnique => e
    Rails.logger.error("Could not add deferred tickets for User #{user.id}: #{e.class}: #{e.message}")
  end
end
