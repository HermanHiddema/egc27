module FriendsPurchaseStatus
  extend ActiveSupport::Concern

  def qualifying_payment_status
    return :invalid if product&.canceled?

    membership_order = product&.order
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
    return "Canceled" if product&.canceled?

    purchase_order = product&.order
    return "Draft" if purchase_order&.draft?
    return "Canceled" if purchase_order&.cancelled?

    case qualifying_payment_status
    when :valid then "Paid"
    when :invalid then "Reversed"
    when :unknown then "Partially reversed — entitlement unresolved"
    else
      return "Payment processing" if purchase_order&.payments&.any? { |payment| payment.status.in?(%w[open pending authorized]) }
      return "Payment failed" if purchase_order&.payments&.any?(&:unsuccessful?)

      "Awaiting payment"
    end
  end
end
