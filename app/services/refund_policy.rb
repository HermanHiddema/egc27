# The EGC 2027 cancellation policy. Amounts are rounded to the nearest cent,
# with half cents rounded up, so calculations do not depend on floating point.
class RefundPolicy
  def self.percentage_on(date)
    raise ArgumentError, "effective date must be a Date" unless date.instance_of?(Date)

    case date
    when ..Date.new(2027, 1, 31) then 100
    when ..Date.new(2027, 3, 31) then 50
    when ..Date.new(2027, 6, 30) then 25
    else 0
    end
  end

  def self.refund_cents(amount_cents:, effective_date:)
    unless amount_cents.is_a?(Integer) && amount_cents >= 0
      raise ArgumentError, "amount must be non-negative integer cents"
    end

    (amount_cents * percentage_on(effective_date) + 50) / 100
  end
end
