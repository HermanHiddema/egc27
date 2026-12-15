class MollieWebhookSimulator
  EVENTS = (Payment::STATUSES + %w[refunded chargebacked timed_out]).freeze
  RemotePayment = Struct.new(:status, :amount, :amount_refunded, :amount_charged_back, keyword_init: true)

  def self.call(payment:, event:, amount: nil)
    raise ArgumentError, "Unknown Mollie event." unless EVENTS.include?(event)
    raise ArgumentError, "Only Mollie payments can be simulated." unless payment.provider == "mollie"

    remote = RemotePayment.new(status: event == "timed_out" ? "expired" : event,
      amount: { value: format("%d.%02d", payment.amount_cents / 100, payment.amount_cents % 100), currency: "EUR" })
    if event.in?(%w[refunded chargebacked])
      raise ArgumentError, "The payment must be paid before simulating a refund or chargeback." unless payment.paid?

      input = amount.to_s.strip.tr(",", ".")
      raise ArgumentError, "Enter a valid amount in euros with at most two decimal places." unless input.match?(/\A\d+(?:\.\d{1,2})?\z/)

      cents = (BigDecimal(input) * 100).to_i
      raise ArgumentError, "The total cannot exceed the payment amount." if cents > payment.amount_cents

      remote.status = "paid"
      value = { value: format("%d.%02d", cents / 100, cents % 100), currency: "EUR" }
      event == "refunded" ? remote.amount_refunded = value : remote.amount_charged_back = value
    end
    payment.sync_from_mollie!(remote)
  end
end
