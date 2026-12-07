class FriendsProgram
  TIERS = YAML.safe_load_file(Rails.root.join("config/friends/prices.yml")).freeze
  CURRENT_BENEFITS_VERSION = "v1".freeze

  def self.enabled?
    ENV["FRIENDS_ENABLED"] == "true"
  end

  def self.benefits(version, tier)
    return [] unless version.to_s.match?(/\Av\d+\z/)

    path = Rails.root.join("config/friends/benefits/#{version}.yml")
    return [] unless path.file?

    YAML.safe_load_file(path).fetch(tier, [])
  end
end
