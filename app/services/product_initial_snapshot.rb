# Captures the purchase's pricing inputs at payment initiation, and finalizes
# that captured data only after the payment has succeeded.
class ProductInitialSnapshot
  class UncertainPurchase < Payment::ReconciliationRequired; end

  ROOM_PRICE_COLUMNS = {
    "single_rooms" => "single_room_price_cents", "double_rooms" => "double_room_price_cents",
    "six_person_rooms" => "six_person_room_price_cents", "mixed_dorm_beds" => "mixed_dorm_bed_price_cents",
    "female_dorm_beds" => "female_dorm_bed_price_cents"
  }.freeze
  ATTENDANCE_OPTIONS = {
    [true, true, true] => "all_events", [true, true, false] => "first_week_plus_weekend",
    [false, true, false] => "weekend_only", [false, true, true] => "weekend_plus_second_week"
  }.freeze

  def self.capture(order:, order_snapshot:)
    products = order.products.includes(:productable).index_by(&:id)
    order_snapshot.fetch("products").to_h do |line|
      product = products.fetch(line.fetch("id"))
      [product.id.to_s, capture_product(product, line)]
    end
  rescue KeyError, ArgumentError, TypeError => e
    raise UncertainPurchase, "Cannot capture purchase details: #{e.message}"
  end

  def self.capture_product(product, line)
    type = line.fetch("type")
    unless type == product.productable_type && line.fetch("item_id") == product.productable_id
      raise ArgumentError, "Product #{product.id}: checkout product identity differs"
    end

    details = line.fetch("details")
    basis = {}
    state = case type
    when "ParticipantTicket"
      attendance = details.fetch("attendance")
      option = ATTENDANCE_OPTIONS.fetch(attendance.values_at("first_week", "weekend", "second_week"))
      age = attendance.fetch("age_group")
      matching = OriginalProductPricing::TICKET_TIERS.select do |tier|
        OriginalProductPricing.ticket_rates(tier:, age_group: age).fetch(option) == line.fetch("price_cents")
      end
      raise ArgumentError, "Product #{product.id}: ticket pricing period is ambiguous or unknown" unless matching.one?

      basis = { "version" => OriginalProductPricing::VERSION, "period" => matching.first,
        "ticket_prices_cents" => OriginalProductPricing.ticket_rates(tier: matching.first, age_group: age) }
      { "participant_id" => details.fetch("participant_id"), "attendance_option" => option, "age_group" => age }
    when "HostelBooking"
      rates = ROOM_PRICE_COLUMNS.transform_values { |column| details.fetch(column) }
      basis = { "version" => "stored-hostel-rates", "priced_on" => details.fetch("priced_on"),
        "room_prices_cents" => rates, "breakfast_price_cents" => details.fetch("breakfast_price_cents") }
      details.slice("arrival_date", "departure_date", *ROOM_PRICE_COLUMNS.keys, "breakfasts").merge("user_id" => product.productable.user_id)
    when "Donation"
      basis = { "method" => "fixed_paid_amount" }
      details.slice("participant_id").merge("show_in_sponsor_list" => product.productable.show_in_sponsor_list)
    when "FriendMembership"
      basis = { "method" => "fixed_paid_amount" }
      details.slice("participant_id", "tier", "benefits_version").merge(
        "show_in_sponsor_list" => product.productable.show_in_sponsor_list, "show_badge" => product.productable.show_badge)
    else
      raise ArgumentError, "Product #{product.id}: unsupported type"
    end
    snapshot = { "product_type" => type, "productable_id" => product.productable_id,
      "price_cents" => line.fetch("price_cents"), "currency" => "EUR",
      "product_properties" => state, "pricing_basis" => basis }.as_json
    if type.in?(%w[ParticipantTicket HostelBooking])
      ProductAdjustmentCalculator.call(snapshot:, current_state: state, new_state: nil, effective_date: Date.new(2027, 1, 1))
    end
    snapshot
  end
  private_class_method :capture_product

  def self.finalize!(payment)
    raise UncertainPurchase, "Only a successful Payment can create initial states" unless payment.persisted? && payment.paid?
    context = payment.purchase_context
    raise UncertainPurchase, "Payment #{payment.id}: original purchase context is missing" unless context.is_a?(Hash)

    payment.order.products.order(:id).each do |product|
      next if product.product_adjustments.exists?(sequence: 0, adjustment_type: "initial_state")

      captured = context.fetch(product.id.to_s)
      # Payments already in flight can still carry the previous snapshot format.
      if captured.fetch("product_id", product.id) != product.id || captured.fetch("order_id", product.order_id) != product.order_id
        raise UncertainPurchase, "Payment #{payment.id}: purchase context identity differs"
      end
      snapshot = captured.except("product_id", "order_id", "original_state").merge(
        "product_properties" => captured.fetch("product_properties") { captured.fetch("original_state") },
        "payment" => { "id" => payment.id, "provider" => payment.provider, "reference" => payment.reference,
          "mollie_payment_id" => payment.mollie_payment_id, "date" => payment.payment_date&.iso8601,
          "paid_recorded_at" => Time.current.iso8601(6) },
        "snapshot_created_at" => Time.current.iso8601(6))
      product.product_adjustments.create!(sequence: 0, adjustment_type: "initial_state", status: "applied", new_state: snapshot)
    end
  rescue KeyError, ActiveRecord::RecordInvalid => e
    raise UncertainPurchase, "Payment #{payment.id}: incomplete purchase context: #{e.message}"
  end
end
