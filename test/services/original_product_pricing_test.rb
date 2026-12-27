require "test_helper"

class OriginalProductPricingTest < ActiveSupport::TestCase
  test "preserves the published hostel rates and breakfast price" do
    assert_equal [6900, 7200, 7500], %w[early regular late].map { |tier| OriginalProductPricing.hostel_rates(tier:).fetch("single_rooms") }
    assert_equal [7900, 8200, 8500], %w[early regular late].map { |tier| OriginalProductPricing.hostel_rates(tier:).fetch("double_rooms") }
    assert_equal [16500, 18000, 19500], %w[early regular late].map { |tier| OriginalProductPricing.hostel_rates(tier:).fetch("six_person_rooms") }
    %w[mixed_dorm_beds female_dorm_beds].each do |room|
      assert_equal [2900, 3200, 3500], %w[early regular late].map { |tier| OriginalProductPricing.hostel_rates(tier:).fetch(room) }
    end
    assert_equal 985, OriginalProductPricing::BREAKFAST_CENTS
  end

  test "ticket rates retain age discounts and whole euro rounding" do
    expected = {
      "all_events" => [22000, 26000, 30000],
      "first_week_plus_weekend" => [16000, 19000, 23000],
      "weekend_only" => [6000, 7000, 8000],
      "weekend_plus_second_week" => [16000, 19000, 23000]
    }
    expected.each do |option, prices|
      assert_equal prices, %w[early regular late].map { |tier| OriginalProductPricing.ticket_rates(tier:, age_group: "18-49").fetch(option) }
    end
    assert_equal 4400, OriginalProductPricing.ticket_rates(tier: "early", age_group: "0-11").fetch("all_events")
    assert_equal 11500, OriginalProductPricing.ticket_rates(tier: "late", age_group: "12-17").fetch("first_week_plus_weekend")
    assert_raises(ArgumentError) { OriginalProductPricing.ticket_rates(tier: "unknown", age_group: "18-49") }
  end
end
