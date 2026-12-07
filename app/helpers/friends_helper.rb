module FriendsHelper
  TIER_BADGE_CLASSES = {
    "white" => "border-gray-300 bg-white text-gray-800",
    "bronze" => "border-amber-500 bg-amber-100 text-amber-900",
    "silver" => "border-slate-400 bg-slate-100 text-slate-900",
    "gold" => "border-yellow-500 bg-yellow-100 text-yellow-900"
  }.freeze

  def friend_tier_badge(membership)
    return "—" unless membership

    content_tag(:span, membership.tier.capitalize,
      class: "inline-flex rounded border px-2 py-1 text-sm font-semibold #{TIER_BADGE_CLASSES.fetch(membership.tier)}")
  end
end
