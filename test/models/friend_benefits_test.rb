require "test_helper"

class FriendBenefitsTest < ActiveSupport::TestCase
  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @participant = participants(:one)
  end

  teardown do
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "paid upgrades add physical benefits and the highest tier controls recognition" do
    bronze, bronze_payment = purchase("bronze", show_badge: true, show_in_sponsor_list: true)
    gold, gold_payment = purchase("gold", show_badge: false, show_in_sponsor_list: false)
    result = FriendBenefits.new(@participant)

    assert_equal gold, result.active_membership
    assert_equal :regular, result.conference_badge_type
    assert_equal 2, result.valid_memberships.size
    assert_equal 2, result.combined_entitlements.find { |benefit| benefit["id"] == "coffee_mug" }["quantity"]
    assert_equal 2, result.combined_entitlements.find { |benefit| benefit["id"] == "simul_seat" }["quantity"]
    assert_equal 60, result.combined_entitlements.find { |benefit| benefit["id"] == "private_pro_session" }["duration_minutes"]

    gold_payment.update!(amount_refunded_cents: gold_payment.amount_cents)
    result = FriendBenefits.new(@participant)
    assert_equal bronze, result.active_membership
    assert_equal :friends, result.conference_badge_type
    assert result.active_membership.show_in_sponsor_list?
    assert_equal 1, result.valid_memberships.size
  end

  test "draft or failed upgrades do not replace a paid tier and same tier is rejected" do
    purchase("silver")
    order = @participant.user.draft_order!
    membership = FriendMembership.new(participant: @participant, tier: "bronze")
    assert_match "Alice Smith already has a Silver membership", membership.purchase_error
    assert_raises(ActiveRecord::RecordInvalid) do
      FriendsPurchaseService.add_membership!(order: order, participant: @participant, tier: "silver", actor: @participant.user)
    end
    assert_equal "silver", FriendBenefits.new(@participant).active_membership.tier
  end

  test "a partial reversal has unknown product attribution" do
    membership, payment = purchase("white", show_badge: true)
    payment.update!(amount_refunded_cents: 500)

    assert_equal :unknown, membership.qualifying_payment_status
    assert_nil FriendBenefits.new(@participant).active_membership
  end

  test "memberships in canceled orders do not block another purchase or confer benefits" do
    order = @participant.user.draft_order!
    FriendsPurchaseService.add_membership!(order: order, participant: @participant, tier: "silver", actor: @participant.user)
    original = order.products.last.productable
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Historical attempt", status: "open")
    order.update_columns(status: "canceled", cancelled_at: Time.current)
    assert_equal "open", payment.reload.status
    assert_nil FriendBenefits.new(@participant.reload).active_membership
    assert_equal "Canceled", original.reload.purchase_status
    assert_nil FriendMembership.new(participant: @participant, tier: "silver").purchase_error
    replacement_order = @participant.user.draft_order!
    FriendsPurchaseService.add_membership!(order: replacement_order, participant: @participant, tier: "silver", actor: @participant.user)
    assert_equal "silver", replacement_order.products.sole.productable.tier
  end

  test "memberships on submitted orders with active payments still prevent competing purchases" do
    order = @participant.user.draft_order!
    FriendsPurchaseService.add_membership!(order: order, participant: @participant, tier: "silver", actor: @participant.user)
    order.payments.create!(amount_cents: order.total_cents, description: "Historical attempt", status: "open")
    order.update_column(:status, "submitted")

    error = FriendMembership.new(participant: @participant, tier: "silver").purchase_error
    assert_match "Friends payment in progress", error
  end

  test "paid membership prices remain frozen" do
    membership, = purchase("white")
    product = membership.product
    assert_raises(ActiveRecord::RecordNotSaved) { product.reprice!(10_000) }
    assert_equal 5_000, product.reload.price_cents
  end

  test "version 1 pairs drinks and Bossche Bol without changing the historical definitions" do
    purchase("bronze")
    benefits = FriendBenefits.new(@participant).combined_entitlements.index_by { |benefit| benefit.fetch("id") }
    assert_equal 2, benefits.fetch("drink_and_bossche_bol").fetch("quantity")
    assert_equal "Welcome drink and Bossche Bol", benefits.fetch("drink_and_bossche_bol").fetch("description")
    assert_not benefits.key?("welcome_drink")
    assert_not benefits.key?("bossche_bol")
    assert_equal %w[welcome_drink bossche_bol], FriendsProgram.benefits("v1", "bronze").first(2).map { |benefit| benefit.fetch("id") }
  end

  private

  def purchase(tier, **preferences)
    order = @participant.user.orders.create!(status: "draft")
    membership = FriendMembership.create!(participant: @participant, tier: tier, **preferences)
    order.products.create!(productable: membership)
    order.update_column(:status, "submitted")
    payment = order.payments.create!(amount_cents: order.total_cents, description: membership.description, status: "paid")
    [membership, payment]
  end
end
