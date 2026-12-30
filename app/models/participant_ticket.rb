# == Schema Information
#
# Table name: participant_tickets
#
#  id                         :bigint           not null, primary key
#  attendance_option_override :string
#  friends_prompt_pending     :boolean          default(FALSE), not null
#  invalidated_at             :datetime
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  participant_id             :bigint           not null
#
# Indexes
#
#  index_participant_tickets_on_participant_id  (participant_id)
#
# Foreign Keys
#
#  fk_rails_...  (participant_id => participants.id)
#
class ParticipantTicket < ApplicationRecord
  def self.display_name
    "participant ticket"
  end

  belongs_to :participant, inverse_of: :participant_tickets
  has_one :product, as: :productable, dependent: :destroy
  has_one :order, through: :product
  has_many :payments, through: :order

  scope :eligible_for_registration_status, -> {
    joins(product: :order).merge(Product.uncanceled).where(invalidated_at: nil, orders: { cancelled_at: nil })
  }

  validates :attendance_option_override, inclusion: { in: -> { Participant::ATTENDANCE_OPTIONS.keys } }, allow_nil: true
  validate :participant_is_player, on: :create

  after_create :add_to_draft_order!

  def valid_admission?
    return false if invalidated_at.present? || product&.canceled?

    ticket_order = product&.order
    return false if ticket_order.nil? || ticket_order.cancelled?

    paid = if ticket_order.association(:payments).loaded?
      ticket_order.payments.any?(&:paid?)
    else
      ticket_order.payments.completed.exists?
    end
    paid && !ticket_order.fully_reversed_for_admission?
  end

  def provisional?
    return false if invalidated_at.present? || product&.canceled?

    ticket_order = product&.order
    return false if ticket_order.nil? || ticket_order.cancelled?
    return true if ticket_order.draft?

    # Snapshot-less Mollie attempts predate the draft-until-paid lifecycle.
    ticket_order.submitted? && ticket_order.payments.any? do |payment|
      payment.provider == "mollie" && payment.order_snapshot.nil? && payment.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES)
    end
  end

  def invalidated_by_full_refund?
    return false if invalidated_at.present?

    ticket_order = association(:product).loaded? ? product&.order : order
    ticket_order.present? && !ticket_order.cancelled? && ticket_order.fully_refunded?
  end

  def invalidated_by_full_reversal?
    return false if invalidated_at.present?

    ticket_order = association(:product).loaded? ? product&.order : order
    ticket_order.present? && !ticket_order.cancelled? && ticket_order.fully_reversed_for_admission?
  end

  def invalidate_admission!
    update!(invalidated_at: Time.current)
  end

  def attendance_option
    attendance_option_override || participant.attendance_option
  end

  # A new payment attempt uses the tier in effect on that date.
  def price_for(date: Date.current)
    CongressPassPricing.new(attendance_option: participant.attendance_option, age_group: participant.age_group, payment_date: date).price_cents
  end

  # Compatibility reader; Product is the sole persisted price authority.
  def price_cents
    product&.price_cents
  end

  private

  def participant_is_player
    errors.add(:participant, "must be a player") if participant && !participant.player?
  end

  def add_to_draft_order!
    participant.user.draft_order!.add_product_to_draft!(self)
    participant.update_column(:ticket_addition_deferred, false) if participant.ticket_addition_deferred?
  end
end
