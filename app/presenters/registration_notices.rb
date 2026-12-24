# Calculates registration notices once per registering user for an overview or detail page.
class RegistrationNotices
  def initialize(participants)
    user_ids = participants.map(&:user_id).compact.uniq
    @groups = Participant.where(user_id: user_ids)
      .includes(:user, participant_tickets: { product: { order: [:payments, :products] } }).group_by(&:user_id)
    @orders = Order.where(user_id: user_ids).includes(:payments, products: :productable).group_by(&:user_id)
    @cache = {}
  end

  def for(participant)
    group = (@cache[participant.user_id] ||= build_group(participant.user_id))
    own, others = group[:participants].partition { |item| item[:participant].id == participant.id }
    { own: own, others: others, orders: group[:orders] }
  end

  def self.any?(notices)
    notices.values.any?(&:any?)
  end

  def self.summary(notices)
    items = notices.values.flatten
    return if items.empty?

    categories = items.map { |item| item[:category] }.uniq
    return "#{items.size} issues" if categories.many?

    labels = {
      missing_admission: ["participant without ticket", "participants without ticket"],
      cancellation: ["participant marked canceled", "participants marked canceled"],
      user_unconfirmed: ["user email not confirmed", "user email not confirmed"],
      unpaid: ["unpaid order", "unpaid orders"],
      draft: ["unfinished basket", "unfinished baskets"],
      processing: ["payment processing", "payments processing"],
      chargeback: ["chargeback", "chargebacks"]
    }
    "#{items.size} #{labels.fetch(categories.first)[items.one? ? 0 : 1]}"
  end

  def self.slice(notices, offset:, limit:)
    remaining = limit
    skipped = offset
    notices.transform_values do |items|
      start = [skipped, items.size].min
      skipped -= start
      selected = items.drop(start).first(remaining)
      remaining -= selected.size
      selected
    end
  end

  private

  def build_group(user_id)
    participant_notices = Array(@groups[user_id]).flat_map do |participant|
      items = []
      if participant.player? && participant.status != "canceled" && !participant.valid_admission? && participant.participant_tickets.none?(&:provisional?)
        items << { kind: :warning, category: :missing_admission, participant: participant, text: "No valid admission ticket." }
      end
      if participant.status.in?(%w[email_confirmed paid]) && !participant.user&.confirmed?
        items << { kind: :info, category: :user_unconfirmed, participant: participant, text: "The registering User has not confirmed their email and cannot sign in yet." }
      end
      if participant.admin_status == "canceled"
        items << { kind: :info, category: :cancellation, participant: participant, text: "Marked canceled by an Admin." }
      end
      items
    end
    order_notices = Array(@orders[user_id]).flat_map do |order|
      items = []
      if order.draft? && order.products.any?
        items << { kind: :info, category: :draft, order: order, text: "Unfinished basket." }
      elsif order.submitted? && !order.cancelled?
        case order.payment_action
        when :pending
          items << { kind: :info, category: :processing, order: order, text: "Payment is still processing." }
        when :pay, :retry, :resume
          bookings = order.products.select { |product| product.productable_type == "HostelBooking" }.map(&:productable).compact
          items << { kind: :warning, category: :unpaid, order: order, text: "Payment is needed.", bookings: bookings }
        end
      end
      if order.payments.any?(&:charged_back?)
        items << { kind: :info, category: :chargeback, order: order, text: "A chargeback was recorded." }
      end
      items
    end
    { participants: participant_notices, orders: order_notices }
  end
end
