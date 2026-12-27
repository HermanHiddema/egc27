# == Schema Information
#
# Table name: orders
#
#  id           :bigint           not null, primary key
#  cancelled_at :datetime
#  status       :string           default("draft"), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  user_id      :bigint           not null
#
# Indexes
#
#  index_orders_on_user_id          (user_id)
#  index_orders_one_draft_per_user  (user_id) UNIQUE WHERE ((status)::text = 'draft'::text)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
class Order < ApplicationRecord
  belongs_to :user
  has_many :products, dependent: :restrict_with_error, inverse_of: :order
  has_many :payments, dependent: :restrict_with_error
  has_paper_trail

  validates :status, inclusion: { in: %w[draft submitted canceled] }
  validate :draft_is_unique_for_user, if: :draft?
  validate :submitted_order_has_products, if: :submitted?
  validate :lifecycle_changes_are_valid, on: :update
  validate :cancellation_changes_are_valid, if: :will_save_change_to_cancelled_at?
  validate :owner_cannot_change_with_products, on: :update
  before_destroy :prepare_draft_for_destruction, prepend: true

  scope :drafts, -> { where(status: "draft") }
  scope :submitted, -> { where(status: "submitted") }
  scope :history, -> { where(status: %w[submitted canceled]) }

  def draft?
    status == "draft"
  end

  def submitted?
    status == "submitted"
  end

  def cancelled?
    status == "canceled" || cancelled_at.present?
  end

  def editable?
    return false unless draft? && !cancelled?

    if association(:payments).loaded?
      payments.none? { |payment| payment.reconciliation_required? || payment.paid? || payment.status.in?(%w[open pending authorized]) }
    else
      !payments.where(reconciliation_required: true).exists? && !payments.pending_or_open.exists? && !payments.completed.exists?
    end
  end

  def edit_restriction_message
    return "Order has a payment under way and cannot be edited." if draft? && payments.pending_or_open.exists?
    return "Order has a payment that needs review and cannot be edited." if draft? && payments.where(reconciliation_required: true).exists?

    "Only draft Orders can be edited."
  end

  def membership_benefits_versions
    return {} unless persisted?

    FriendMembership.joins(:product).where(products: { order_id: id }).pluck(:id, :benefits_version).to_h.transform_keys(&:to_s)
  end

  def add_product_to_draft!(productable)
    with_lock do
      reload
      raise ActiveRecord::RecordNotSaved, "Payment is underway; this basket cannot be changed." unless editable?
      products.create!(productable: productable)
    end
  end

  def change_draft_owner!(new_owner, clear_products: false)
    new_owner.with_lock do
      with_lock do
        raise ActiveRecord::RecordNotSaved, "Only draft Orders can change owner." unless editable?
        raise ActiveRecord::RecordNotSaved, "An Order with payment history cannot change owner." if payments.exists?
        if !clear_products && products.where(productable_type: %w[ParticipantTicket Donation FriendMembership]).exists?
          raise ActiveRecord::RecordNotSaved, "An Order with participant tickets or Friends products cannot change owner."
        end
        if new_owner.orders.drafts.where.not(id: id).exists?
          raise ActiveRecord::RecordNotSaved, "This user already has a draft Order. Review it before changing the owner."
        end
        if clear_products
          empty_basket!
        else
          products.includes(:productable).each { |product| product.productable.update!(user: new_owner) }
        end
        @changing_draft_owner = true
        update!(user: new_owner)
      ensure
        @changing_draft_owner = false
      end
    end
  end

  def owner_change_token(new_owner)
    signed_id(purpose: owner_change_purpose(new_owner), expires_in: 30.minutes)
  end

  def owner_change_confirmed?(new_owner, token)
    self.class.find_signed(token.to_s, purpose: owner_change_purpose(new_owner)) == self
  end

  def remove_basket_product!(product_id)
    with_lock do
      raise ActiveRecord::RecordNotSaved, "Only draft Orders can be edited." unless editable?

      product = products.find(product_id)
      item = product.productable
      product.destroy!
      item.destroy!
      products.reset
    end
  end

  def empty_basket!
    with_lock do
      raise ActiveRecord::RecordNotSaved, "Only draft Orders can be edited." unless editable?

      products.pluck(:id).each { |product_id| remove_basket_product!(product_id) }
    end
  end

  def add_participant_ticket!(participant)
    with_lock do
      raise ActiveRecord::RecordNotSaved, "Only draft Orders can be edited." unless editable?
      raise ActiveRecord::RecordNotSaved, "All participant tickets must belong to the Order owner." unless participant.user_id == user_id

      ticket = participant.add_ticket_to_draft_order!
      raise ActiveRecord::RecordNotSaved, "The ticket was added to a different draft Order." unless ticket.order.id == id

      ticket
    end
  end

  def prepare_for_payment!
    with_lock do
      raise ActiveRecord::RecordNotSaved, "This Order cannot be paid." unless editable?
      if friends_products_blocked?
        errors.add(:base, "Friends purchases are currently disabled")
        raise ActiveRecord::RecordInvalid.new(self)
      end
      if products.empty?
        errors.add(:products, "must include at least one product")
        raise ActiveRecord::RecordInvalid.new(self)
      end

      products.includes(:productable).each do |product|
        unless product.valid?
          errors.add(:base, "A product is invalid: #{product.errors.full_messages.to_sentence}")
          raise ActiveRecord::RecordInvalid.new(self)
        end

        if product.productable.is_a?(FriendMembership) && (message = product.productable.purchase_error)
          errors.add(:base, message)
          raise ActiveRecord::RecordInvalid.new(self)
        end

        next unless product.productable.is_a?(ParticipantTicket)
        unless product.productable.participant.can_purchase_ticket?
          errors.add(:base, "A participant can no longer purchase this ticket")
          raise ActiveRecord::RecordInvalid.new(self)
        end
      end

      OrderRepricingService.call(order: self, date: Date.current)
    end
  end

  def finalize_payment!(payment)
    raise ActiveRecord::RecordNotSaved, "Payment does not belong to this Order." unless payment.order_id == id
    raise ActiveRecord::RecordNotSaved, "Only a successful Payment can finalize an Order." unless payment.persisted? && payment.paid?
    raise Payment::ReconciliationRequired, "This Order has a Payment requiring reviewed reconciliation." if payments.where(reconciliation_required: true).exists?
    raise Payment::ReconciliationRequired, "Canceled Orders cannot be paid." if cancelled?
    raise Payment::ReconciliationRequired, "Another Payment has already succeeded." if payments.completed.where.not(id: payment.id).exists?
    if payments.pending_or_open.where.not(id: payment.id).exists?
      Rails.logger.error("Payment #{payment.id} succeeded while another Payment for Order #{id} is active; reconciliation required")
      raise Payment::ReconciliationRequired, "Another Payment is active; reconciliation is required."
    end

    if payment.order_snapshot.present?
      current = PaymentOrderSnapshot.capture(self)
      unless payment.order_snapshot == current && payment.amount_cents == total_cents
        Rails.logger.error("Payment #{payment.id} does not match Order #{id}; reconciliation required")
        raise Payment::ReconciliationRequired, "Payment and Order no longer match; reconciliation is required."
      end
    elsif draft?
      raise Payment::ReconciliationRequired, "Payment snapshot is missing; reconciliation is required."
    end

    ProductInitialSnapshot.finalize!(payment)

    return if submitted? # Legacy unpaid submitted Orders remain supported until backfill.

    @submitting = true
    update!(status: "submitted")
  ensure
    @submitting = false
  end

  def friends_products_blocked?
    return false if FriendsProgram.enabled?

    if association(:products).loaded?
      products.any? { |product| product.productable_type.in?(%w[Donation FriendMembership]) }
    else
      products.where(productable_type: %w[Donation FriendMembership]).exists?
    end
  end

  def friends_purchase_error
    return "Friends purchases are currently disabled" if friends_products_blocked?

    products.includes(:productable).each do |product|
      next unless product.productable.is_a?(FriendMembership)

      message = product.productable.purchase_error
      return message if message
    end
    nil
  end

  def total_cents
    Product.where(order_id: id).sum(:price_cents)
  end

  def display_total_cents
    return products.to_a.sum { |product| product.price_cents.to_i } if association(:products).loaded?

    total_cents
  end

  def fully_refunded?
    total = display_total_cents
    return false unless total.positive?

    payments.to_a.any? { |payment| payment.paid? && payment.amount_refunded_cents == total }
  end

  # Refunds and chargebacks are attributable to tickets only when the entire
  # payment has been reversed, not when a mixed order is partially reversed.
  def fully_reversed_for_admission?
    return true if fully_refunded?

    total = display_total_cents
    return false unless total.positive?

    payments.to_a.any? do |payment|
      payment.paid? && payment.amount_cents == total &&
        payment.amount_refunded_cents.to_i + payment.amount_charged_back_cents.to_i >= total
    end
  end

  def products_for_display
    product_records = products.to_a
    if product_records.any? { |product| !product.association(:productable).loaded? }
      ActiveRecord::Associations::Preloader.new(records: product_records, associations: :productable).call
    end
    product_records.sort_by do |product|
      type_order = { "ParticipantTicket" => 0, "HostelBooking" => 1, "Donation" => 2, "FriendMembership" => 3 }.fetch(product.productable_type, 4)
      [type_order, product.created_at, product.id]
    end
  end

  def cancellable?
    return false unless submitted? && !cancelled?

    if association(:payments).loaded?
      payments.none?(&:paid?) && payments.none?(&:reconciliation_required?) && payments.none? { |payment| payment.status.in?(%w[open pending authorized]) }
    else
      !payments.completed.exists? && !payments.pending_or_open.exists? && !payments.where(reconciliation_required: true).exists?
    end
  end

  def cancel!
    with_lock do
      reload
      unless cancellable?
        errors.add(:base, "This order cannot be cancelled because it is paid, has a payment in progress, or is already cancelled.")
        raise ActiveRecord::RecordInvalid.new(self)
      end

      products.includes(:productable).each do |product|
        ticket = product.productable
        ticket.invalidate_admission! if ticket.is_a?(ParticipantTicket) && ticket.invalidated_at.nil?
      end

      @cancelling = true
      begin
        update!(cancelled_at: Time.current)
      ensure
        @cancelling = false
      end
    end
  end

  # Used only by the historical correction while holding the Order lock.
  # Original tickets stay untouched and remain available for reconciliation.
  def cancel_historical_unpaid!
    raise ActiveRecord::RecordNotSaved, "Order cannot be corrected" unless cancellable?

    @correcting_historical = true
    update!(status: "canceled", cancelled_at: Time.current)
  ensure
    @correcting_historical = false
  end

  # Used only by the historical correction while holding the Order lock.
  def return_historical_to_draft!
    raise ActiveRecord::RecordNotSaved, "Order cannot be corrected" unless cancellable?

    @returning_historical_to_draft = true
    update!(status: "draft")
  ensure
    @returning_historical_to_draft = false
  end

  def restore_historical_for_manual_payment!
    raise ActiveRecord::RecordNotSaved, "Order is not an eligible historical correction" unless cancelled? && HistoricalOrderCorrection.exists?(order_id: id)

    @restoring_historical = true
    update!(status: "submitted", cancelled_at: nil)
  ensure
    @restoring_historical = false
  end

  alias amount_cents total_cents

  def closed?
    return true if cancelled?

    association(:payments).loaded? ? payments.any?(&:paid?) : payments.completed.exists?
  end

  def outstanding_payment?
    submitted? && payment_action != :closed
  end

  def primary_payment
    ordered = payments.to_a.sort_by { |payment| [payment.created_at, payment.id] }.reverse
    ordered.find(&:paid?) || ordered.find { |payment| payment_processing?(payment) } ||
      ordered.find { |payment| payment.status == "open" && payment.provider == "mollie" } || ordered.first
  end

  # Open Mollie checkouts can be resumed; other active payments must finish first.
  def payment_action
    if association(:payments).loaded?
      payment_records = payments.to_a
      return :closed if cancelled? || payment_records.any?(&:paid?)
      return :pending if payment_records.any?(&:reconciliation_required?)
      return :pending if payment_records.any? { |payment| payment_processing?(payment) }
      return :resume if payment_records.any? { |payment| payment.status == "open" && payment.provider == "mollie" }

      return payment_records.any? ? :retry : :pay
    end

    return :closed if closed?
    return :pending if payments.where(reconciliation_required: true).exists?
    return :pending if payments.where(status: %w[pending authorized]).exists? || payments.where(status: "open").where.not(provider: "mollie").exists?
    return :resume if payments.where(status: "open", provider: "mollie").exists?

    payments.exists? ? :retry : :pay
  end

  private

  def payment_processing?(payment)
    payment.status.in?(%w[pending authorized]) || (payment.status == "open" && payment.provider != "mollie")
  end

  def owner_change_purpose(new_owner)
    contents = products.order(:id).pluck(:id, :price_cents, :updated_at)
    "owner_change:#{user_id}:#{new_owner.id}:#{Digest::SHA256.hexdigest(contents.to_json)}"
  end

  def owner_cannot_change_with_products
    errors.add(:user, "cannot change while the order contains products") if will_save_change_to_user_id? && products.exists? && !@changing_draft_owner
    errors.add(:user, "cannot change after a payment attempt") if will_save_change_to_user_id? && payments.exists?
  end

  def draft_is_unique_for_user
    return unless self.class.drafts.where(user_id: user_id).where.not(id: id).exists?

    errors.add(:user, "already has a draft order")
  end

  def submitted_order_has_products
    errors.add(:products, "must include at least one product") if products.empty?
  end

  def lifecycle_changes_are_valid
    return unless will_save_change_to_status?

    old_status, new_status = status_change_to_be_saved
    return if old_status == "draft" && new_status == "submitted" && @submitting
    return if old_status == "submitted" && new_status == "canceled" && @correcting_historical
    return if old_status == "submitted" && new_status == "draft" && @returning_historical_to_draft
    return if old_status == "canceled" && new_status == "submitted" && @restoring_historical

    errors.add(:status, "can only change through order submission")
  end

  def cancellation_changes_are_valid
    return if @restoring_historical && cancelled_at.nil? && cancelled_at_in_database.present?

    valid_cancellation = (@cancelling || @correcting_historical) && cancelled_at.present? && cancelled_at_in_database.nil? && (submitted? || @correcting_historical) &&
      !payments.completed.exists? && !payments.pending_or_open.exists?
    return if valid_cancellation

    errors.add(:cancelled_at, "can only be set through the cancellation action on an unpaid order")
  end

  def prepare_draft_for_destruction
    if draft? && payments.empty?
      products.reload.each do |product|
        productable = product.productable
        product.destroy!
        productable.destroy! if productable.is_a?(ParticipantTicket) || productable.is_a?(HostelBooking) || productable.is_a?(Donation) || productable.is_a?(FriendMembership)
      end
      products.reset
      return
    end

    errors.add(:base, "submitted orders and their financial history cannot be deleted")
    throw :abort
  end
end
