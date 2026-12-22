require "test_helper"

class FriendsVisibilityTest < ActionDispatch::IntegrationTest
  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @participant = participants(:one)
  end

  teardown do
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "public page uses configured benefits and registration links" do
    get friends_path
    assert_response :success
    FriendsProgram::TIERS.each do |tier, price|
      assert_includes response.body, tier.capitalize
      assert_includes response.body, Settlement.format_cents(price)
      FriendsProgram.benefits(FriendsProgram::CURRENT_BENEFITS_VERSION, tier).each do |benefit|
        assert_includes response.body, benefit["description"] unless benefit["id"].in?(%w[welcome_drink bossche_bol])
      end
    end
    assert_not_includes response.body, "version #{FriendsProgram::CURRENT_BENEFITS_VERSION.delete_prefix('v')}"
    assert_select "h1", text: "Support the EGC"
    assert_select "section h2", text: "Friends of DraGo"
    assert_select "section#donations h2", text: "Donations"
    assert_select "a[href=?]", sponsors_path(anchor: "friends-and-donors"), text: "Friends/sponsor list", minimum: 1
    assert_select "a[href=?]", new_participant_path, text: "Register to donate"
    assert_select "a[href=?]", friends_path(anchor: "donations"), text: "donation"
    assert_select "a[href=?]", friends_path(anchor: "donations"), text: "See below"
  end

  test "donations section explains support and links to sponsors and email" do
    get friends_path
    assert_select "#donations p", text: "Make a donation to support the EGC. Donations support the congress but do not grant Friends membership benefits. You can choose to be acknowledged in the Friends/sponsor list and other named acknowledgments. DraGo appreciates your support!"
    assert_select "#donations a[href=?]", sponsors_path(anchor: "friends-and-donors"), text: "Friends/sponsor list"
    assert_select "#donations a[href='mailto:sponsoring@egc2027.nl'].text-brand-blue-700.underline"
  end

  test "flag controls public access and admin can preview" do
    ENV.delete("FRIENDS_ENABLED")
    get friends_path
    assert_response :not_found
    sign_in users(:admin)
    get friends_path
    assert_response :success
    assert_includes response.body, "Admin preview"
  end

  test "signed in actions point to existing basket forms" do
    sign_in users(:one)
    get friends_path
    assert_select "a[href=?]", new_membership_order_path(from: "friends"), text: "Join Friends"
    assert_select "a[href=?]", new_donation_order_path(from: "friends"), text: "Donate"
    assert_select "a[href=?]", new_donation_order_path(from: "friends"), text: "donation"
    assert_select "a[href=?]", friends_path(anchor: "donations"), text: "See below"
  end

  test "paid recognition respects highest tier and independent donations" do
    membership, payment = paid_membership("white", show_badge: true, show_in_sponsor_list: true)
    get participants_path
    assert_select "img[alt=?]", "Friends of DraGo - White"
    get sponsors_path
    assert_includes response.body, @participant.first_name
    assert_select "a[href=?]", friends_path, text: "Contribute"
    payment.update!(amount_refunded_cents: payment.amount_cents)
    get participants_path
    assert_select "img[alt=?]", "Friends of DraGo - White", false
    get sponsors_path
    assert_select "h2", text: "Donors and Friend of DraGo", count: 0
  end

  test "historical purchases remain available and private" do
    membership, = paid_membership("white")
    ENV.delete("FRIENDS_ENABLED")
    sign_in users(:one)
    get friends_purchases_path
    assert_response :success
    assert_includes response.body, "White membership"
    get friend_membership_path(membership)
    assert_response :success
    sign_out users(:one)
    sign_in users(:admin)
    get friend_membership_path(membership)
    assert_response :not_found
  end

  test "draft donations are listed, grouped by order and protected by ownership" do
    sign_in users(:one)
    get friends_purchases_path
    assert_select "#user-menu a", text: "My donations and memberships", count: 0
    order = users(:one).draft_order!
    FriendsPurchaseService.add_donation!(order: order, participant: @participant, amount_cents: 2_000, actor: users(:one), show_in_sponsor_list: true)
    FriendsPurchaseService.add_membership!(order: order, participant: @participant, tier: "white", actor: users(:one))
    donation = Donation.find_by!(participant: @participant)
    get friends_purchases_path
    assert_response :success
    assert_select "#user-menu a", text: "My donations and benefits"
    assert_includes response.body, "Basket item"
    assert_select "a[href=?]", donation_path(donation)
    get donation_path(donation)
    assert_response :success
    get participant_path(@participant)
    assert_select "section", text: /Orders/ do
      assert_select "a[href=?]", order_path, text: "Order ##{order.id}", count: 1
      assert_select "a[href=?]", donation_path(donation)
    end
    sign_out users(:one)
    sign_in users(:admin)
    get donation_path(donation)
    assert_response :not_found
    get admin_participant_path(@participant)
    assert_select "#participant-orders a[href=?]", admin_order_path(order), text: "Order ##{order.id}", count: 1
  end

  test "highest paid membership controls recognition while donations are independent" do
    paid_membership("white", show_badge: true, show_in_sponsor_list: true)
    gold, = paid_membership("gold", show_badge: false, show_in_sponsor_list: false)
    get participants_path
    assert_select "img[alt=?]", "Friends of DraGo - White", false
    assert_select "img[alt=?]", "Friends of DraGo - Gold", false
    get sponsors_path
    assert_select "h2", text: "Donors and Friend of DraGo", count: 0

    order = @participant.user.orders.create!(status: "draft")
    donation = Donation.create!(participant: @participant, show_in_sponsor_list: true)
    order.products.create!(productable: donation, price_cents: 2_000)
    order.update_column(:status, "submitted")
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Donation", status: "paid")
    get sponsors_path
    assert_select "h2", text: "Donors and Friend of DraGo"
    assert_select "#friends-and-donors p", text: "#{@participant.first_name} #{@participant.last_name}", count: 1
    payment.update!(amount_refunded_cents: 100)
    get sponsors_path
    assert_select "h2", text: "Donors and Friend of DraGo", count: 0
    assert_equal :valid, gold.qualifying_payment_status
  end

  test "tier cards are links only for signed in users and preselect valid tiers" do
    get friends_path
    assert_select "a[href^=?]", new_membership_order_path, count: 0
    assert_select "section[class*='bg-[#eabf9b]']", text: /Bronze/
    assert_select "section[class*='bg-[#ffe49a]']", text: /Gold/
    sign_in users(:one)
    get friends_path
    FriendsProgram::TIERS.each_key do |tier|
      get friends_path
      assert_select "a[href=?] section", new_membership_order_path(tier: tier, from: "friends"), count: 1
      get new_membership_order_path(tier: tier)
      assert_select "input[name=?][value=?][checked]", "friend_membership[tier]", tier, count: 1
    end
    get new_membership_order_path(tier: "invalid")
    assert_select "input[name=?][value=?][checked]", "friend_membership[tier]", "bronze", count: 1
    assert_select "input[name=?][checked]", "friend_membership[tier]", count: 1
  end

  test "support is a top-level link beside Contact and sponsors remains under Who is here" do
    menu = menus(:primary)
    who = menu.menu_items.create!(label: "Who is here", url: "#", position: 20)
    sponsor = menu.menu_items.create!(label: "Sponsors", url: "/sponsors", position: 21)
    menu.menu_items.create!(label: "Contact", url: "/contact", position: 22)
    get friends_path
    assert_select "details", text: /Who is here/ do
      assert_select "a[href=?]", sponsors_path, text: "Sponsors", count: 1
      assert_select "a[href=?]", friends_path, count: 0
    end
    assert_select "#menu-item-#{who.id}" do
      assert_select "a[href=?]", sponsors_path, text: "Sponsors", count: 1
      assert_select "a[href=?]", friends_path, count: 0
    end
    assert_select "#site-menu-panel a[href='/contact'] + a[href=?]", friends_path, text: "Support the EGC", count: 2
    assert_nil sponsor.reload.parent_id

    ENV.delete("FRIENDS_ENABLED")
    get sponsors_path
    assert_select "#site-menu-panel a[href=?]", friends_path, count: 0
    assert_select "#menu-item-#{who.id} a[href=?]", sponsors_path, count: 1
    sign_in users(:admin)
    get sponsors_path
    assert_select "#site-menu-panel a[href='/contact'] + a[href=?]", friends_path, text: "Support the EGC", count: 2
  end

  test "support remains available when the header has no Contact item" do
    get friends_path
    assert_select "#site-menu-panel a[href=?]", friends_path, text: "Support the EGC", count: 2
  end

  test "account menu places join immediately before sign out and empty sections say None" do
    sign_in users(:one)
    get friends_purchases_path
    assert_select "#user-menu > a:last-of-type", text: "Join Friends"
    assert_select "section p", text: "None", count: 2
  end

  test "header donation link respects authentication and availability" do
    get friends_path
    assert_select "a.header-action-link[href=?]", friends_path(anchor: "donations"), text: "Donate"
    sign_in users(:one)
    get friends_path
    assert_select "a.header-action-link[href=?]", new_donation_order_path, text: "Donate"
    ENV.delete("FRIENDS_ENABLED")
    get participants_path
    assert_select "a.header-action-link", text: "Donate", count: 0
    sign_out users(:one)
    sign_in users(:admin)
    get participants_path
    assert_select "a.header-action-link[href=?]", new_donation_order_path, text: "Donate"
  end

  test "online badges link to Friends information" do
    paid_membership("white", show_badge: true)
    get participants_path
    assert_select "a[href=?] img[alt=?]", friends_path, "Friends of DraGo - White"
  end

  private

  def paid_membership(tier, **preferences)
    order = @participant.user.orders.create!(status: "draft")
    membership = FriendMembership.create!(participant: @participant, tier: tier, **preferences)
    order.products.create!(productable: membership)
    order.update_column(:status, "submitted")
    payment = order.payments.create!(amount_cents: order.total_cents, description: membership.description, status: "paid")
    [membership, payment]
  end
end
