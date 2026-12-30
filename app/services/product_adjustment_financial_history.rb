class ProductAdjustmentFinancialHistory
  class Uncertain < StandardError; end

  def initialize(product:, adjustments:)
    @product = product
    @adjustments = adjustments
  end

  def self.upgrade_payment_ids(adjustments)
    adjustments.filter_map do |adjustment|
      next unless adjustment.additional_charge_cents.positive?

      references = adjustment.settlement_references
      references["payment_id"] if references.is_a?(Hash) && references["payment_id"].is_a?(Integer)
    end
  end

  def call(purchase)
    verify_order_payments!(purchase)
    upgrades = upgrade_payments!
    refunds = [purchase, *upgrades].flat_map { |payment| verified_refunds!(payment) }
    refund_amounts = refunds.to_h
    refunded_cents = refund_amounts.values.sum
    reserved_refund_cents = expected_refunds!(refund_amounts)

    {
      paid_adjustments_cents: upgrades.sum(&:amount_cents),
      refunded_cents:,
      reserved_refund_cents:,
      payment_ids: [purchase.id, *upgrades.map(&:id)],
      attributable_refunds: refunds
    }
  end

  private

  def verify_order_payments!(purchase)
    order = @product.order
    attempts = order.payments.to_a
    if attempts.select(&:paid?).map(&:id) != [purchase.id] ||
        attempts.any? { |payment| payment.reconciliation_required? || payment.status.in?(Payment::RETRYABLE_MOLLIE_STATUSES) } ||
        purchase.amount_cents != order.total_cents
      uncertain!("The original Order and successful Payment could not be matched.")
    end
    if attempts.reject(&:paid?).any? { |payment| payment.refunded? || payment.charged_back? ||
        payment_deductions(Refund, payment).exists? || payment_deductions(Chargeback, payment).exists? }
      uncertain!("A Payment attempt has an unexpected reversal.")
    end
  end

  def upgrade_payments!
    charges = @adjustments.select { |adjustment| adjustment.additional_charge_cents.positive? }
    ids = self.class.upgrade_payment_ids(charges)
    if ids.size != charges.size || ids.uniq != ids
      uncertain!("An earlier charge has no unique successful Payment reference.")
    end

    payments = Payment.includes(:order).where(id: ids).index_by(&:id)
    charges.zip(ids).map do |adjustment, id|
      payment = payments[id]
      if !payment&.paid? || payment.reconciliation_required? || payment.order.cancelled? || !payment.order.submitted? ||
          payment.order_id == @product.order_id || payment.order.user_id != @product.order.user_id ||
          payment.amount_cents != adjustment.additional_charge_cents ||
          ProductAdjustment.applied.where("settlement_references -> 'payment_id' = to_jsonb(?::bigint)", id).where.not(id: adjustment.id).exists?
        uncertain!("An earlier charge could not be matched to its successful Payment.")
      end
      payment
    end
  end

  def verified_refunds!(payment)
    if payment.amount_charged_back_cents != 0 || payment_deductions(Chargeback, payment).exists?
      uncertain!("A chargeback affects a Payment used by this Product.")
    end

    total = payment.amount_refunded_cents
    unless total.is_a?(Integer) && total.between?(0, payment.amount_cents)
      uncertain!("A Payment has an unknown or inconsistent refunded amount.")
    end

    records = payment_deductions(Refund, payment).order(:id).to_a
    if records.any? && (records.any? { |refund| !valid_deduction?(refund, payment) } ||
        records.sum(&:amount_cents) != total)
      uncertain!("Recorded refunds and the Payment's refunded amount disagree.")
    end
    return [] if total.zero?
    return mixed_order_refunds!(records) if payment.order_id == @product.order_id && @product.order.products.count != 1

    return [["payment:#{payment.id}", total]] if records.empty?

    records.map { |refund| ["refund:#{refund.id}", refund.amount_cents] }
  end

  def valid_deduction?(refund, payment)
    refund.status == "refunded" && refund.amount_cents.to_i.positive? &&
      (refund.payment_id.nil? || refund.payment_id == payment.id) &&
      (refund.mollie_payment_id.blank? || refund.mollie_payment_id == payment.mollie_payment_id)
  end

  def expected_refunds!(refund_amounts)
    expectations = @adjustments.select { |adjustment| adjustment.refund_cents.positive? }
    return 0 if expectations.empty?

    matched = []
    reserved = expectations.sum do |adjustment|
      references = adjustment.settlement_references
      ids = references["refund_ids"] if references.is_a?(Hash)
      ids ||= []
      unless ids.is_a?(Array) && ids.all? { |id| id.is_a?(Integer) }
        uncertain!("An earlier expected refund has invalid settlement references.")
      end
      keys = ids.map { |id| "refund:#{id}" }
      if keys.uniq != keys || keys.intersect?(matched) || (keys - refund_amounts.keys).any?
        uncertain!("An earlier expected refund could not be matched to its settlement.")
      end
      matched.concat(keys)
      settled = keys.sum { |key| refund_amounts.fetch(key) }
      uncertain!("An earlier expected refund was overpaid.") if settled > adjustment.refund_cents

      adjustment.refund_cents - settled
    end
    known_refunds = previous_refund_inputs
    if reserved.positive? && (refund_amounts.keys - matched).any? { |key| refund_amounts.fetch(key) > known_refunds.fetch(key, 0) }
      uncertain!("An actual refund may already cover an earlier expected refund.")
    end
    reserved
  end

  def mixed_order_refunds!(records)
    if records.empty?
      uncertain!("An Order refund could apply to more than one Product.")
    end

    references = ProductAdjustment.applied.actual_adjustments.where(product_id: @product.order.products.select(:id))
      .pluck(:product_id, :settlement_references)
    records.filter_map do |refund|
      matches = references.select do |_product_id, reference|
        reference.is_a?(Hash) && reference["refund_ids"].is_a?(Array) && reference["refund_ids"].include?(refund.id)
      end
      uncertain!("An Order refund could apply to more than one Product.") unless matches.one?

      ["refund:#{refund.id}", refund.amount_cents] if matches.first.first == @product.id
    end
  end

  def previous_refund_inputs
    @adjustments.each_with_object({}) do |adjustment, amounts|
      inputs = adjustment.calculation_inputs
      previous_refunds = inputs["attributable_refunds"] if inputs.is_a?(Hash)
      next unless previous_refunds.is_a?(Array)

      previous_refunds.each do |reference, cents|
        next unless reference.is_a?(String) && cents.is_a?(Integer) && cents.positive?

        amounts[reference] = [amounts.fetch(reference, 0), cents].max
      end
    end
  end

  def payment_deductions(model, payment)
    scope = model.where(payment_id: payment.id)
    return scope if payment.mollie_payment_id.blank?

    scope.or(model.where(mollie_payment_id: payment.mollie_payment_id))
  end

  def uncertain!(message)
    raise Uncertain, "#{message} Manual reconciliation is required."
  end
end
