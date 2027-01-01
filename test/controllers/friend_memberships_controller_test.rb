require "test_helper"

class FriendMembershipsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @participant = participants(:one)
    sign_in users(:one)
  end

  teardown do
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "participant with no active membership or donations has no support block" do
    draft = @participant.user.draft_order!
    draft.products.create!(productable: FriendMembership.create!(participant: @participant, tier: "white"))
    get participant_path(@participant)
    assert_response :success
    assert_select "h2", text: "Friend benefits", count: 0
    assert_select "h2", text: "Donations", count: 0
  end

  test "donations display independently of an active membership" do
    draft = @participant.user.draft_order!
    draft.products.create!(productable: Donation.create!(participant: @participant), price_cents: 2_000)
    get participant_path(@participant)
    assert_response :success
    assert_select "h2", text: "Donations"
    assert_select "h2", text: "Friend benefits", count: 0
    assert_match "20.00", response.body
  end

  test "one active membership shows one benefits list and links to private details" do
    membership = purchase("white", show_badge: true)
    get participant_path(@participant)
    assert_response :success
    assert_select "a[href=?]", friend_membership_path(membership), text: "White"
    assert_select "h3", text: "Benefits"
    assert_select "h3", text: "Combined entitlements", count: 0
    assert_select "h3", text: "Packages by membership", count: 0
    assert_match "1 × Welcome drink and Bossche Bol", response.body
    assert_no_match "Other friend memberships:", response.body

    get friend_membership_path(membership)
    assert_response :success
    assert_match "50.00", response.body
    assert_match "Show my online and physical conference badges:", response.body
    assert_select "a[href=?]", submitted_order_path(membership.order), text: "Order ##{membership.order.id}"

    sign_out users(:one)
    sign_in users(:two)
    get friend_membership_path(membership)
    assert_response :not_found
  end

  test "several memberships show active and other links with cumulative benefits" do
    bronze = purchase("bronze")
    gold = purchase("gold")
    get participant_path(@participant)
    assert_response :success
    assert_select "a[href=?]", friend_membership_path(gold), text: "Gold"
    assert_select "a[href=?]", friend_membership_path(bronze), text: "Bronze"
    assert_match "Other friend memberships:", response.body
    assert_select "h3", text: "Combined entitlements"
    assert_select "h3", text: "Packages by membership"
    assert_match "3 × Welcome drink and Bossche Bol", response.body
  end

  test "Admin participant view simplifies a single tier and links to its detail" do
    membership = purchase("white", show_badge: true)
    sign_out users(:one)
    sign_in users(:admin)

    get admin_participant_path(@participant)
    assert_response :success
    assert_select "a[href=?]", admin_friend_membership_path(membership), text: "White"
    assert_select "h3", text: "Benefits"
    assert_select "h3", text: "Combined entitlements", count: 0
    assert_select "h3", text: "Packages by membership", count: 0
    assert_select "form[action=?]", friend_membership_recognition_admin_participant_path(@participant, membership_id: membership.id), count: 0

    get admin_friend_membership_path(membership)
    assert_response :success
    assert_select "form[action=?] input[type=submit][value=?]", friend_membership_recognition_admin_participant_path(@participant, membership_id: membership.id), "Update preferences"
    assert_no_match "This is not the active membership", response.body
  end

  test "Admin donation recognition uses the preferences button label" do
    donation = Donation.create!(participant: @participant)
    @participant.user.draft_order!.products.create!(productable: donation, price_cents: 2_000)
    sign_out users(:one)
    sign_in users(:admin)

    get admin_participant_path(@participant)
    assert_select "form[action=?] input[type=submit][value=?]", donation_recognition_admin_participant_path(@participant, donation_id: donation.id), "Update preferences"
  end

  test "Admin inactive membership corrections explain active visibility and preserve financial details" do
    bronze = purchase("bronze")
    gold = purchase("gold", show_badge: true)
    original_amount = bronze.product.price_cents
    sign_out users(:one)
    sign_in users(:admin)

    get admin_participant_path(@participant)
    assert_select "a[href=?]", admin_friend_membership_path(gold), text: "Gold"
    assert_select "a[href=?]", admin_friend_membership_path(bronze), text: "Bronze"
    assert_select "h3", text: "Combined entitlements"
    assert_select "h3", text: "Packages by membership"

    get admin_friend_membership_path(bronze)
    assert_response :success
    assert_match "will not affect the visibility of the active Gold membership", response.body
    patch friend_membership_recognition_admin_participant_path(@participant, membership_id: bronze.id), params: {
      friend_membership: { show_badge: "1", show_in_sponsor_list: "1", tier: "gold" }
    }
    assert_redirected_to admin_friend_membership_path(bronze)
    assert bronze.reload.show_badge?
    assert_equal "bronze", bronze.tier
    assert_equal original_amount, bronze.product.reload.price_cents
    assert_equal gold, FriendBenefits.new(@participant).active_membership
  end

  test "regular users cannot access Admin membership details" do
    membership = purchase("white")
    get admin_friend_membership_path(membership)
    assert_redirected_to root_path
  end

  test "submitted Order views link membership and participant separately" do
    membership = purchase("white")
    order = membership.order
    [submitted_orders_path, submitted_order_path(order)].each do |path|
      get path
      assert_response :success
      assert_select "a[href=?]", friend_membership_path(membership), text: "White Friends membership"
      assert_select "a[href=?]", participant_path(@participant), text: "Alice Smith"
    end

    sign_out users(:one)
    sign_in users(:admin)
    get admin_order_path(order)
    assert_response :success
    assert_select "a[href=?]", admin_friend_membership_path(membership, from_order: "1"), text: "White Friends membership"
    assert_select "a[href=?]", admin_participant_path(@participant), text: "Alice Smith"
  end

  test "Admin Orders Products column has short labels without links" do
    order = @participant.user.draft_order!
    order.products.create!(productable: FriendMembership.create!(participant: @participant, tier: "white"))
    order.products.create!(productable: Donation.create!(participant: @participant), price_cents: 2_000)
    order.update_column(:status, "submitted")
    sign_out users(:one)
    sign_in users(:admin)

    get admin_orders_path
    assert_response :success
    assert_select "tr[data-clickable-row-url-value=?]", admin_order_path(order) do
      assert_select "td:nth-child(4)" do
        assert_select "li", text: "White membership"
        assert_select "li", text: "Donation"
        assert_select "a", count: 0
      end
    end
  end

  test "a divider separates Friends benefits from Donations on participant details" do
    purchase("white")
    order = @participant.user.draft_order!
    order.products.create!(productable: Donation.create!(participant: @participant), price_cents: 2_000)
    get participant_path(@participant)
    assert_select "hr + h2", text: "Donations"

    sign_out users(:one)
    sign_in users(:admin)
    get admin_participant_path(@participant)
    assert_select "hr + h3", text: "Donations"
  end

  private

  def purchase(tier, **preferences)
    order = @participant.user.draft_order!
    membership = FriendMembership.create!(participant: @participant, tier: tier, **preferences)
    order.products.create!(productable: membership)
    order.update_column(:status, "submitted")
    order.payments.create!(amount_cents: order.total_cents, description: membership.description, status: "paid")
    membership
  end
end
