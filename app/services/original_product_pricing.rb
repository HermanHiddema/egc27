# Frozen EGC 2027 pricing schedule. Copy the selected rates into the purchase
# snapshot: this version must never be edited after snapshots have been created.
class OriginalProductPricing
  VERSION = "egc2027-v1".freeze
  TICKET_PRICES_EUR = {
    "all_events" => [190, 220, 260, 300].freeze,
    "first_week_plus_weekend" => [130, 160, 190, 230].freeze,
    "weekend_only" => [50, 60, 70, 80].freeze,
    "weekend_plus_second_week" => [130, 160, 190, 230].freeze
  }.freeze
  HOSTEL_PRICES_CENTS = {
    "single_rooms" => [6900, 7200, 7500].freeze,
    "double_rooms" => [7900, 8200, 8500].freeze,
    "six_person_rooms" => [16500, 18000, 19500].freeze,
    "mixed_dorm_beds" => [2900, 3200, 3500].freeze,
    "female_dorm_beds" => [2900, 3200, 3500].freeze
  }.freeze
  BREAKFAST_CENTS = 985
  TICKET_TIERS = %w[special early regular late].freeze
  HOSTEL_TIERS = %w[early regular late].freeze
  AGE_NUMERATORS = { "0-11" => 20, "12-17" => 50, "18-49" => 100, "50+" => 100 }.freeze

  def self.ticket_rates(tier:, age_group:)
    index = TICKET_TIERS.index(tier.to_s)
    numerator = AGE_NUMERATORS[age_group]
    raise ArgumentError, "unknown ticket tier or age group" unless index && numerator

    TICKET_PRICES_EUR.transform_values { |prices| ((prices.fetch(index) * numerator + 50) / 100) * 100 }
  end

  def self.hostel_rates(tier:)
    index = HOSTEL_TIERS.index(tier.to_s)
    raise ArgumentError, "unknown hostel tier" unless index

    HOSTEL_PRICES_CENTS.transform_values { |prices| prices.fetch(index) }
  end
end
