require "test_helper"

class ProductAdjustmentCalculatorTest < ActiveSupport::TestCase
  def ticket_snapshot
    { product_type: "ParticipantTicket", currency: "EUR", price_cents: 16000,
      product_properties: { age_group: "18-49", attendance_option: "first_week_plus_weekend" },
      pricing_basis: { ticket_prices_cents: { all_events: 22000, first_week_plus_weekend: 16000,
        weekend_only: 6000, weekend_plus_second_week: 16000 } } }
  end

  def ticket(option)
    { attendance_option: option, age_group: "18-49" }
  end

  test "upgrade retains original rate and downgrade applies policy" do
    up = ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("first_week_plus_weekend"),
      new_state: ticket("all_events"), effective_date: Date.new(2027, 8, 1))
    assert_equal 6000, up.additional_charge_cents
    down = ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("all_events"),
      new_state: ticket("first_week_plus_weekend"), effective_date: Date.new(2027, 3, 15), applied_charge_cents: 6000)
    assert_equal 3000, down.refund_cents
  end

  test "an immutable legacy snapshot works with the new adjustment state format" do
    snapshot = ticket_snapshot
    snapshot[:original_state] = snapshot.delete(:product_properties)

    result = ProductAdjustmentCalculator.call(snapshot:,
      current_state: { product_properties: ticket("first_week_plus_weekend") },
      new_state: { product_properties: ticket("all_events") },
      effective_date: Date.new(2027, 1, 30))

    assert_equal 6000, result.additional_charge_cents
  end

  test "expected refunds are capped by the recorded Product value and earlier expectations" do
    result = ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("all_events"),
      new_state: nil, effective_date: Date.new(2027, 1, 1), applied_charge_cents: 6000, prior_expected_refunds_cents: 5000)
    assert_equal 17000, result.refund_cents
  end

  test "donations and memberships can only be cancelled" do
    %w[Donation FriendMembership].each do |type|
      snapshot = { product_type: type, currency: "EUR", price_cents: 10001 }
      result = ProductAdjustmentCalculator.call(snapshot:, current_state: {}, new_state: nil, effective_date: Date.new(2027, 4, 1))
      assert_equal 2500, result.refund_cents
      assert_raises(ArgumentError) { ProductAdjustmentCalculator.call(snapshot:, current_state: {}, new_state: {}, effective_date: Date.new(2027, 4, 1)) }
    end
  end

  test "hostel dates and breakfast use saved nightly rates" do
    state = { arrival_date: "2027-07-24", departure_date: "2027-07-26", breakfasts: 1,
      single_rooms: 1, double_rooms: 0, six_person_rooms: 0, mixed_dorm_beds: 0, female_dorm_beds: 0 }
    snapshot = { product_type: "HostelBooking", currency: "EUR", price_cents: 15770,
      product_properties: state,
      pricing_basis: { room_prices_cents: { single_rooms: 6900, double_rooms: 7900, six_person_rooms: 16500,
        mixed_dorm_beds: 2900, female_dorm_beds: 2900 }, breakfast_price_cents: 985 } }
    result = ProductAdjustmentCalculator.call(snapshot:, current_state: state,
      new_state: state.merge(departure_date: "2027-07-27"), effective_date: Date.new(2027, 8, 1))
    assert_equal 7885, result.additional_charge_cents
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot:, current_state: state,
        new_state: state.merge(single_rooms: 2), effective_date: Date.new(2027, 1, 1))
    end
  end

  test "hostel breakfast changes use the preserved per-night breakfast rate" do
    state = { arrival_date: "2027-07-24", departure_date: "2027-07-26", breakfasts: 0,
      single_rooms: 1, double_rooms: 0, six_person_rooms: 0, mixed_dorm_beds: 0, female_dorm_beds: 0 }
    snapshot = { product_type: "HostelBooking", currency: "EUR", price_cents: 13800, product_properties: state,
      pricing_basis: { room_prices_cents: { single_rooms: 6900, double_rooms: 7900, six_person_rooms: 16500,
        mixed_dorm_beds: 2900, female_dorm_beds: 2900 }, breakfast_price_cents: 985 } }
    result = ProductAdjustmentCalculator.call(snapshot:, current_state: state,
      new_state: state.merge(breakfasts: 1, arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26)),
      effective_date: Date.new(2027, 7, 1))
    assert_equal 1970, result.additional_charge_cents
  end

  test "calculations do not consult the current pricing configuration" do
    snapshot = ticket_snapshot
    snapshot[:pricing_basis][:ticket_prices_cents][:all_events] = 25_000
    result = ProductAdjustmentCalculator.call(snapshot:, current_state: ticket("first_week_plus_weekend"),
      new_state: ticket("all_events"), effective_date: Date.new(2027, 8, 1))
    assert_equal 9000, result.additional_charge_cents
  end

  test "rejects changing the ticket age category" do
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("all_events"),
        new_state: ticket("weekend_only").merge(age_group: "0-11"), effective_date: Date.new(2027, 1, 1))
    end
  end

  test "cancellation at zero percent still returns zero without an additional charge" do
    result = ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("first_week_plus_weekend"),
      new_state: nil, effective_date: Date.new(2027, 7, 1))
    assert_equal 0, result.refund_cents
    assert_equal 0, result.additional_charge_cents
    assert_equal 0, result.new_value_cents
  end

  test "rejects inconsistent history and original prices" do
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot: ticket_snapshot.merge(price_cents: 15999),
        current_state: ticket("first_week_plus_weekend"), new_state: nil, effective_date: Date.new(2027, 1, 1))
    end
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("first_week_plus_weekend"),
        new_state: nil, effective_date: Date.new(2027, 1, 1), prior_expected_refunds_cents: 16001)
    end
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot: ticket_snapshot, current_state: ticket("all_events"),
        new_state: nil, effective_date: Date.new(2027, 1, 1))
    end
  end

  test "hostel calculations use changed historical room types and reject a new room reduction" do
    state = { arrival_date: "2027-07-24", departure_date: "2027-07-26", breakfasts: 0,
      single_rooms: 2, double_rooms: 0, six_person_rooms: 0, mixed_dorm_beds: 0, female_dorm_beds: 0 }
    snapshot = { product_type: "HostelBooking", currency: "EUR", price_cents: 27_600, product_properties: state,
      pricing_basis: { room_prices_cents: { single_rooms: 6900, double_rooms: 7900, six_person_rooms: 16500,
        mixed_dorm_beds: 2900, female_dorm_beds: 2900 }, breakfast_price_cents: 985 } }
    current = state.merge(single_rooms: 0, double_rooms: 1)
    date = Date.new(2027, 3, 15)
    result = ProductAdjustmentCalculator.call(snapshot:, current_state: current,
      new_state: current.merge(departure_date: "2027-07-25"), effective_date: date)
    assert_equal [15_800, 7900, 3950], [result.current_value_cents, result.new_value_cents, result.refund_cents]

    cancellation = ProductAdjustmentCalculator.call(snapshot:, current_state: current, new_state: nil, effective_date: date)
    assert_equal 7900, cancellation.refund_cents

    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot:, current_state: state, new_state: state.merge(single_rooms: 1), effective_date: date)
    end
    assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot:, current_state: current, new_state: state.merge(single_rooms: 1), effective_date: date)
    end
    error = assert_raises(ArgumentError) do
      ProductAdjustmentCalculator.call(snapshot:, current_state: state.merge(single_rooms: 3), new_state: nil, effective_date: date)
    end
    assert_equal "current entitlement exceeds the recorded Product value", error.message
  end
end
