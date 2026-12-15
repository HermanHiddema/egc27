require "test_helper"

class FriendsProgramTest < ActiveSupport::TestCase
  test "tier prices and versioned packages are defined centrally" do
    assert_equal 5_000, FriendsProgram::TIERS.fetch("white")
    assert_equal 50_000, FriendsProgram::TIERS.fetch("gold")
    bronze = FriendsProgram.benefits("v1", "bronze").index_by { |benefit| benefit.fetch("id") }
    gold = FriendsProgram.benefits("v1", "gold").index_by { |benefit| benefit.fetch("id") }
    assert_equal 2, bronze.fetch("simul_seat").fetch("quantity")
    assert_equal 60, gold.fetch("private_pro_session").fetch("duration_minutes")
    assert_not gold.key?("simul_seat")
  end

  test "unknown benefit versions are not read from arbitrary paths" do
    assert_empty FriendsProgram.benefits("../../database", "white")
  end

  test "a disabled program blocks submission of a draft containing a donation" do
    previous = ENV.delete("FRIENDS_ENABLED")
    participant = participants(:one)
    order = participant.user.draft_order!
    donation = Donation.create!(participant: participant)
    order.products.create!(productable: donation, price_cents: 2_000)

    assert_raises(ActiveRecord::RecordInvalid) { order.prepare_for_payment! }
    assert order.reload.draft?
    assert_includes order.errors.full_messages.join, "disabled"
  ensure
    ENV["FRIENDS_ENABLED"] = previous if previous
  end

  test "a product cannot belong to another participant's order" do
    donation = Donation.create!(participant: participants(:one))
    order = users(:two).draft_order!
    product = order.products.build(productable: donation, price_cents: 2_000)
    assert_not product.valid?
    assert_includes product.errors[:order], "must belong to the item's owner"
  end

  test "new payment attempts for submitted Friends Orders are blocked when disabled" do
    previous = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    participant = participants(:one)
    order = participant.user.draft_order!
    order.products.create!(productable: Donation.create!(participant: participant), price_cents: 2_000)
    order.update_column(:status, "submitted")
    ENV.delete("FRIENDS_ENABLED")

    payment = order.payments.build(amount_cents: order.total_cents, description: "Donation", status: "open")
    assert_not payment.valid?
    assert_includes payment.errors.full_messages.join, "disabled"
    assert_equal 2_000, order.total_cents
  ensure
    previous ? ENV["FRIENDS_ENABLED"] = previous : ENV.delete("FRIENDS_ENABLED")
  end

  test "Donation prices cannot be changed through repricing" do
    previous = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    participant = participants(:one)
    order = participant.user.draft_order!
    product = order.products.create!(productable: Donation.create!(participant: participant), price_cents: 2_000)

    assert_raises(ActiveRecord::RecordNotSaved) { product.reprice!(5_000) }
    assert_equal 2_000, product.reload.price_cents
  ensure
    previous ? ENV["FRIENDS_ENABLED"] = previous : ENV.delete("FRIENDS_ENABLED")
  end
end
