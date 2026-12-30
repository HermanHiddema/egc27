# == Schema Information
#
# Table name: product_adjustments
#
#  id                      :bigint           not null, primary key
#  additional_charge_cents :integer          default(0), not null
#  adjustment_type         :string           not null
#  calculation_inputs      :jsonb            not null
#  currency                :string           default("EUR"), not null
#  effective_date          :date
#  new_state               :jsonb            not null
#  previous_state          :jsonb            not null
#  reason                  :text
#  refund_cents            :integer          default(0), not null
#  sequence                :integer          not null
#  settlement_references   :jsonb            not null
#  status                  :string           not null
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  admin_id                :bigint
#  product_id              :bigint           not null
#
# Indexes
#
#  index_product_adjustments_on_admin_id                 (admin_id)
#  index_product_adjustments_on_product_id               (product_id)
#  index_product_adjustments_on_product_id_and_sequence  (product_id,sequence) UNIQUE
#  index_product_adjustments_one_pending_per_product     (product_id) UNIQUE WHERE (((adjustment_type)::text <> 'initial_state'::text) AND ((status)::text = 'pending'::text))
#
# Foreign Keys
#
#  fk_rails_...  (admin_id => users.id)
#  fk_rails_...  (product_id => products.id)
#
class ProductAdjustment < ApplicationRecord
  TYPES = %w[initial_state change cancellation].freeze
  STATUSES = %w[pending applied abandoned].freeze

  belongs_to :product, inverse_of: :product_adjustments
  belongs_to :admin, class_name: "User", optional: true

  scope :actual_adjustments, -> { where.not(adjustment_type: "initial_state") }
  scope :applied, -> { where(status: "applied") }

  validates :adjustment_type, inclusion: { in: TYPES }
  validates :status, inclusion: { in: STATUSES }
  validates :sequence, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, uniqueness: { scope: :product_id }
  validates :additional_charge_cents, :refund_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :currency, inclusion: { in: ["EUR"] }
  validates :effective_date, :admin, presence: true, unless: :initial_state?
  validate :valid_initial_state
  validate :state_shape
  validate :applied_state_snapshots
  validate :initial_purchase_is_paid, if: :initial_state?
  validate :initial_snapshot_is_complete, if: :initial_state?
  validate :next_sequence_and_no_pending, on: :create, unless: :initial_state?
  validate :identity_is_immutable, on: :update
  validate :only_one_financial_direction
  validate :admin_has_privileges, if: -> { admin.present? }
  before_update :prevent_changes_to_applied
  before_destroy :prevent_changes_to_applied

  def self.create_next!(product:, **attributes)
    product.with_lock do
      raise ActiveRecord::RecordNotSaved, "Initial state is required" unless product.product_adjustments.exists?(sequence: 0, adjustment_type: "initial_state")
      raise ActiveRecord::RecordNotSaved, "An adjustment is already pending" if product.product_adjustments.actual_adjustments.exists?(status: "pending")

      product.product_adjustments.create!(**attributes, sequence: product.product_adjustments.maximum(:sequence).to_i + 1)
    end
  end

  def initial_state?
    adjustment_type == "initial_state"
  end

  def label
    initial_state? ? "Initial state" : "Adjustment #{sequence}"
  end

  private

  def valid_initial_state
    if initial_state?
      errors.add(:sequence, "must be 0") unless sequence == 0
      errors.add(:status, "must be applied") unless status == "applied"
      errors.add(:base, "Initial state is not a financial adjustment") unless additional_charge_cents == 0 && refund_cents == 0
    elsif sequence.to_i <= 0
      errors.add(:sequence, "must be greater than 0")
    end
  end

  def only_one_financial_direction
    errors.add(:base, "Cannot charge and refund at the same time") if additional_charge_cents.to_i.positive? && refund_cents.to_i.positive?
  end

  def initial_purchase_is_paid
    errors.add(:product, "must belong to a paid order") unless product&.order&.payments&.completed&.exists?
  end

  def initial_snapshot_is_complete
    snapshot = new_state
    unless snapshot.is_a?(Hash) && product &&
        snapshot["product_type"] == product.productable_type && snapshot["productable_id"] == product.productable_id &&
        snapshot["price_cents"].is_a?(Integer) && snapshot["price_cents"].positive? &&
        snapshot["currency"] == "EUR" && snapshot["product_properties"].is_a?(Hash) && snapshot["product_properties"].present? &&
        snapshot["pricing_basis"].is_a?(Hash) && snapshot["pricing_basis"].present? && snapshot["snapshot_created_at"].present? &&
        snapshot["payment"].is_a?(Hash) && product.order.payments.completed.exists?(id: snapshot.dig("payment", "id"))
      errors.add(:new_state, "must contain the original product, pricing and successful payment details")
    end
  end

  def state_shape
    [:previous_state, :new_state].each do |attribute|
      state = self[attribute]
      next if state == {}
      if !state.is_a?(Hash) || !state["product_properties"].is_a?(Hash) || state.keys.intersect?(%w[product_id order_id original_state])
        errors.add(attribute, "must wrap product properties and omit redundant Product and Order IDs")
      end
    end
  end

  def applied_state_snapshots
    return unless status == "applied" && !initial_state?

    before_properties = require_product_properties(:previous_state)
    after_properties = require_product_properties(:new_state)
    return unless adjustment_type == "cancellation"

    validate_cancellation_snapshots
    if before_properties && after_properties && !before_properties.eql?(after_properties)
      errors.add(:new_state, "must preserve the product properties from the previous state")
    end
  end

  def require_product_properties(attribute)
    state = self[attribute]
    properties = state["product_properties"] if state.is_a?(Hash)
    return properties if properties.is_a?(Hash) && properties.present?

    errors.add(attribute, "must contain product properties for an applied adjustment")
    nil
  end

  def validate_cancellation_snapshots
    unless previous_state.is_a?(Hash) && previous_state["canceled"] == false
      errors.add(:previous_state, "must explicitly record that the product was not canceled")
    end
    unless new_state.is_a?(Hash) && new_state["canceled"] == true
      errors.add(:new_state, "must explicitly record that the product is canceled")
    end
  end

  def next_sequence_and_no_pending
    return unless product

    adjustments = product.product_adjustments
    unless adjustments.exists?(sequence: 0, adjustment_type: "initial_state")
      errors.add(:product, "must have an initial state")
      return
    end
    if product.canceled? || adjustments.applied.exists?(adjustment_type: "cancellation")
      errors.add(:product, "has already been canceled")
    end
    errors.add(:sequence, "must be the next sequence") unless sequence == adjustments.maximum(:sequence).to_i + 1
    errors.add(:base, "An adjustment is already pending") if adjustments.actual_adjustments.exists?(status: "pending")
  end

  def identity_is_immutable
    if will_save_change_to_product_id? || will_save_change_to_sequence? || will_save_change_to_adjustment_type?
      errors.add(:base, "Adjustment identity cannot be changed")
    end
    if status_in_database == "abandoned" && will_save_change_to_status?
      errors.add(:status, "cannot change after an adjustment is abandoned")
    end
  end

  def admin_has_privileges
    errors.add(:admin, "must be an admin") unless admin.admin?
  end

  def prevent_changes_to_applied
    return unless status_in_database == "applied"

    errors.add(:base, "Applied adjustments are immutable")
    throw :abort
  end
end
