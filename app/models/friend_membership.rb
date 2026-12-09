# == Schema Information
#
# Table name: friend_memberships
#
#  id                   :bigint           not null, primary key
#  benefits_version     :string           not null
#  show_badge           :boolean          default(FALSE), not null
#  show_in_sponsor_list :boolean          default(FALSE), not null
#  tier                 :string           not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  participant_id       :bigint           not null
#
# Indexes
#
#  index_friend_memberships_on_participant_id  (participant_id)
#
# Foreign Keys
#
#  fk_rails_...  (participant_id => participants.id)
#
class FriendMembership < ApplicationRecord
  has_paper_trail
  belongs_to :participant
  has_one :product, as: :productable, dependent: :destroy
  has_one :order, through: :product

  attribute :benefits_version, :string, default: FriendsProgram::CURRENT_BENEFITS_VERSION

  validates :tier, inclusion: { in: FriendsProgram::TIERS.keys }
  validates :benefits_version, presence: true
  validate :benefits_version_exists
  validate :financial_details_unchanged, on: :update

  def self.display_name
    "Friends membership"
  end

  def description
    "#{tier.capitalize} Friends membership for #{participant.first_name} #{participant.last_name}"
  end

  def price_for
    FriendsProgram::TIERS.fetch(tier)
  end

  def benefits
    FriendsProgram.benefits(benefits_version, tier)
  end

  def refresh_benefits_version!(version)
    raise ActiveRecord::RecordNotSaved, "Only draft memberships can refresh benefits" unless order&.draft?

    @refreshing_benefits = true
    update!(benefits_version: version)
  ensure
    @refreshing_benefits = false
  end

  def qualifying_payment_status
    membership_order = association(:product).loaded? ? product&.order : order
    return :unpaid unless membership_order && !membership_order.cancelled?

    payment = membership_order.payments.find(&:paid?)
    return :unpaid unless payment
    return :unknown if payment.amount_refunded_cents.nil? || payment.amount_charged_back_cents.nil?
    reversed = payment.amount_refunded_cents + payment.amount_charged_back_cents
    return :invalid if reversed >= payment.amount_cents
    return :unknown if reversed.positive?

    :valid
  end

  def purchase_status
    return "Draft" if order&.draft?
    return "Canceled" if order&.cancelled?

    case qualifying_payment_status
    when :valid then "Paid"
    when :invalid then "Reversed"
    when :unknown then "Partially reversed — entitlement unresolved"
    else
      return "Payment processing" if order&.payments&.any? { |payment| payment.status.in?(%w[open pending authorized]) }
      return "Payment failed" if order&.payments&.any?(&:unsuccessful?)

      "Awaiting payment"
    end
  end

  def purchase_error
    name = "#{participant.first_name} #{participant.last_name}"
    if order&.draft? || order.nil?
      draft = participant.friend_memberships.joins(product: :order).where(orders: { status: "draft" }).where.not(id: id).exists?
      return "#{name} already has a Friends membership in a draft Order. Remove it before adding another." if draft
    end

    pending = participant.friend_memberships.joins(product: { order: :payments })
      .where(payments: { status: %w[open pending authorized] }).where.not(id: id).exists?
    return "#{name} already has a Friends payment in progress. Complete it before adding another membership." if pending

    active = FriendBenefits.new(participant).active_membership
    if active && active.id != id && FriendsProgram::TIERS.keys.index(tier) <= FriendsProgram::TIERS.keys.index(active.tier)
      return "#{name} already has a #{active.tier.capitalize} membership, so they cannot use this #{tier.capitalize} membership."
    end

    nil
  end

  private

  def benefits_version_exists
    return if tier.blank? || FriendsProgram.benefits(benefits_version, tier).any?

    errors.add(:benefits_version, "must identify a defined benefits package")
  end

  def financial_details_unchanged
    if will_save_change_to_participant_id? || will_save_change_to_tier? || (will_save_change_to_benefits_version? && !@refreshing_benefits)
      errors.add(:base, "Membership details cannot be changed")
    end
  end
end
