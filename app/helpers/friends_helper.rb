module FriendsHelper
  TIER_CARD_CLASSES = {
    "white" => "border-neutral-400 bg-white text-neutral-900",
    "bronze" => "border-amber-400 bg-amber-100 text-amber-950",
    "silver" => "border-slate-400 bg-slate-100 text-slate-900",
    "gold" => "border-yellow-400 bg-yellow-100 text-yellow-950"
  }.freeze

  TIER_BADGE_CLASSES = {
    "white" => "border-gray-300 bg-white text-gray-800",
    "bronze" => "border-amber-500 bg-amber-100 text-amber-900",
    "silver" => "border-slate-400 bg-slate-100 text-slate-900",
    "gold" => "border-yellow-500 bg-yellow-100 text-yellow-900"
  }.freeze

  def public_friend_badge(participant)
    return unless friends_visible?

    membership = FriendBenefits.new(participant).active_membership
    return unless membership&.show_badge?

    label = "Friends of DraGo - #{membership.tier.capitalize}"
    image_tag "friends/badges/#{membership.tier}.svg", alt: label, title: label, class: "inline-block h-4 w-4 align-middle ml-1"
  end

  def participant_order_status(order)
    return "Order canceled" if order.cancelled?
    return "Basket item" if order.draft?

    case order.payment_action
    when :closed then "Paid"
    when :pending then "Payment processing"
    when :resume then "Payment open"
    when :retry then "Payment failed"
    else "Awaiting payment"
    end
  end

  def friend_tier_badge(membership)
    return "—" unless membership

    content_tag(:span, membership.tier.capitalize,
      class: "inline-flex rounded border px-2 py-1 text-sm font-semibold #{TIER_BADGE_CLASSES.fetch(membership.tier)}")
  end
end
