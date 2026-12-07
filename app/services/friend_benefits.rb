class FriendBenefits
  def initialize(participant)
    @participant = participant
  end

  def valid_memberships
    memberships = if @participant.association(:friend_memberships).loaded?
      @participant.friend_memberships.to_a
    else
      @participant.friend_memberships.includes(product: { order: :payments }).to_a
    end
    @valid_memberships ||= memberships.select do |membership|
      membership.qualifying_payment_status == :valid
    end
  end

  def active_membership
    valid_memberships.max_by do |membership|
      [FriendsProgram::TIERS.keys.index(membership.tier), membership.created_at, membership.id]
    end
  end

  def conference_badge_type
    active_membership&.show_badge? ? :friends : :regular
  end

  def benefits_by_membership
    valid_memberships.to_h { |membership| [membership, membership.benefits] }
  end

  def combined_entitlements
    benefits_by_membership.values.flatten.each_with_object({}) do |benefit, combined|
      key = [benefit["id"], benefit["category"], benefit["duration_minutes"]]
      if combined.key?(key)
        combined[key]["quantity"] += benefit.fetch("quantity")
      else
        combined[key] = benefit.dup
      end
    end.values
  end
end
