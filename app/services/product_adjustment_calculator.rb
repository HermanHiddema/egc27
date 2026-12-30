# Pure calculation against a preserved purchase snapshot. All monetary values
# in the input and result are integer euro cents.
class ProductAdjustmentCalculator
  Result = Data.define(:additional_charge_cents, :refund_cents, :refund_percentage,
    :current_value_cents, :new_value_cents, :remaining_paid_cents)

  ROOM_TYPES = HostelPricing::ROOM_TYPES.keys.freeze
  PRODUCT_TYPES = %w[ParticipantTicket HostelBooking Donation FriendMembership].freeze
  HOSTEL_CHANGE_FIELDS = (%w[arrival_date departure_date breakfasts] + ROOM_TYPES).freeze

  def self.call(snapshot:, current_state:, new_state:, effective_date:, paid_adjustments_cents: 0, refunded_cents: 0,
    reserved_refund_cents: 0)
    new(snapshot:, current_state:, new_state:, effective_date:, paid_adjustments_cents:, refunded_cents:, reserved_refund_cents:).call
  end

  def initialize(snapshot:, current_state:, new_state:, effective_date:, paid_adjustments_cents:, refunded_cents:,
    reserved_refund_cents:)
    unless snapshot.is_a?(Hash) && current_state.is_a?(Hash) && (new_state.nil? || new_state.is_a?(Hash))
      raise ArgumentError, "snapshot and entitlement states must be hashes"
    end

    @snapshot = snapshot.deep_stringify_keys
    @current = entitlement_properties(current_state)
    @new = entitlement_properties(new_state) if new_state
    @date = effective_date
    @paid_adjustments = cents!(paid_adjustments_cents)
    @refunded = cents!(refunded_cents)
    @reserved_refund = cents!(reserved_refund_cents)
  end

  # A nil new state means cancellation. Paid adjustment contributions must
  # include only successful additional payments; refunds must include previously
  # completed refunds attributable to this product.
  def call
    type = @snapshot.fetch("product_type")
    raise ArgumentError, "unsupported product type" unless PRODUCT_TYPES.include?(type)
    raise ArgumentError, "unsupported currency" unless @snapshot.fetch("currency") == "EUR"

    original_price = cents!(@snapshot.fetch("price_cents"))
    raise ArgumentError, "original price must be positive" if original_price.zero?
    remaining_paid = original_price + @paid_adjustments - @refunded - @reserved_refund
    raise ArgumentError, "refunds exceed paid contributions" if remaining_paid.negative?

    percentage = RefundPolicy.percentage_on(@date)
    if type.in?(%w[Donation FriendMembership])
      raise ArgumentError, "this product only supports cancellation" unless @new.nil?
      raise ArgumentError, "this product cannot have paid upgrades" unless @paid_adjustments.zero?
      current_value = original_price
      new_value = 0
    else
      original_properties = original_product_properties
      raise ArgumentError, "original price does not match preserved pricing" unless value_for(type, original_properties) == original_price
      validate_fixed_properties!(type, original_properties, @current)
      current_value = value_for(type, @current)
      raise ArgumentError, "current entitlement exceeds paid contributions" if current_value > original_price + @paid_adjustments
      new_value = @new ? value_for(type, @new) : 0
      validate_change!(type) if @new
    end

    difference = new_value - current_value
    refund = difference.negative? ? RefundPolicy.refund_cents(amount_cents: -difference, effective_date: @date) : 0
    Result.new(additional_charge_cents: [difference, 0].max, refund_cents: [refund, remaining_paid].min,
      refund_percentage: percentage, current_value_cents: current_value, new_value_cents: new_value,
      remaining_paid_cents: remaining_paid)
  rescue KeyError, TypeError, NoMethodError => e
    raise ArgumentError, "invalid calculation input: #{e.message}"
  end

  private

  def original_product_properties
    # Snapshots written before the rename remain immutable.
    @snapshot.fetch("product_properties") { @snapshot.fetch("original_state") }
  end

  def entitlement_properties(state)
    state = state.deep_stringify_keys
    properties = state.fetch("product_properties", state)
    raise ArgumentError, "product properties must be a hash" unless properties.is_a?(Hash)

    properties
  end

  def value_for(type, state)
    case type
    when "ParticipantTicket" then ticket_value(state)
    when "HostelBooking" then hostel_value(state)
    end
  end

  def ticket_value(state)
    option = state.fetch("attendance_option")
    raise ArgumentError, "unsupported attendance option" unless Participant::ATTENDANCE_OPTIONS.key?(option)
    raise ArgumentError, "price category differs from purchase" unless state.fetch("age_group") == original_product_properties.fetch("age_group")

    cents!(@snapshot.fetch("pricing_basis").fetch("ticket_prices_cents").fetch(option))
  end

  def hostel_value(state)
    arrival = date!(state.fetch("arrival_date"))
    departure = date!(state.fetch("departure_date"))
    unless arrival >= HostelPricing::FIRST_ARRIVAL_DATE && departure <= HostelPricing::LAST_DEPARTURE_DATE && departure > arrival
      raise ArgumentError, "invalid stay dates"
    end

    rooms = ROOM_TYPES.map { |key| quantity!(state.fetch(key)) }
    breakfasts = quantity!(state.fetch("breakfasts"))
    beds = ROOM_TYPES.zip(rooms).sum { |room, quantity| quantity * HostelPricing::ROOM_TYPES.fetch(room).fetch(:beds) }
    raise ArgumentError, "invalid room or breakfast quantities" unless beds.positive? && breakfasts <= beds

    rates = @snapshot.fetch("pricing_basis").fetch("room_prices_cents")
    nightly = ROOM_TYPES.zip(rooms).sum { |key, quantity| quantity * cents!(rates.fetch(key)) }
    nightly += breakfasts * cents!(@snapshot.fetch("pricing_basis").fetch("breakfast_price_cents"))
    nightly * (departure - arrival).to_i
  end

  def date!(value)
    value.instance_of?(Date) ? value : Date.iso8601(value)
  rescue Date::Error, TypeError
    raise ArgumentError, "invalid stay dates"
  end

  def validate_change!(type)
    allowed = type == "ParticipantTicket" ? %w[attendance_option] : HOSTEL_CHANGE_FIELDS
    keys = @current.keys | @new.keys
    raise ArgumentError, "unsupported entitlement change" if keys.any? { |key| !allowed.include?(key) && @current[key] != @new[key] }
    if type == "HostelBooking" && ROOM_TYPES.any? { |key| @new.fetch(key) > @current.fetch(key) }
      raise ArgumentError, "room quantities cannot increase"
    end
  end

  def validate_fixed_properties!(type, original, current)
    editable = type == "ParticipantTicket" ? %w[attendance_option] : HOSTEL_CHANGE_FIELDS
    keys = original.keys | current.keys
    raise ArgumentError, "current entitlement differs from original category" if keys.any? { |key| !editable.include?(key) && original[key] != current[key] }
    if type == "HostelBooking" && ROOM_TYPES.any? { |key| quantity!(current.fetch(key)) > quantity!(original.fetch(key)) }
      raise ArgumentError, "current room quantities exceed the original booking"
    end
  end

  def cents!(value)
    raise ArgumentError, "amount must be non-negative integer cents" unless value.is_a?(Integer) && value >= 0
    value
  end

  def quantity!(value)
    raise ArgumentError, "quantity must be an integer between 0 and 99" unless value.is_a?(Integer) && value.between?(0, 99)
    value
  end
end
