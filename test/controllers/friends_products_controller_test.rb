require "test_helper"

class FriendsProductsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
  end

  teardown do
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "regular users cannot open or create Friends products while disabled" do
    ENV.delete("FRIENDS_ENABLED")
    sign_in users(:one)
    assert_no_difference ["Order.count", "Donation.count", "Product.count"] do
      get new_donation_order_path
      assert_response :not_found
      post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "20" } }
      assert_response :not_found
    end
  end

  test "recognition defaults to checked and preserves unchecked choices after errors" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)

    [[new_donation_order_path, "donation"], [new_membership_order_path, "friend_membership"]].each do |path, scope|
      get path
      assert_response :success
      assert_select "input[type=checkbox][name='#{scope}[show_in_sponsor_list]'][checked]"
    end

    assert_select "input[type=checkbox][name='friend_membership[show_badge]'][checked]"

    post create_donation_order_path, params: { donation: { participant_id: "", amount_option: "", show_in_sponsor_list: "0" } }
    assert_response :unprocessable_entity
    assert_select "input[type=checkbox][name='donation[show_in_sponsor_list]'][checked]", count: 0

    post create_membership_order_path, params: { friend_membership: { participant_id: "", tier: "", show_badge: "0", show_in_sponsor_list: "0" } }
    assert_response :unprocessable_entity
    assert_select "input[type=checkbox][name='friend_membership[show_in_sponsor_list]'][checked]", count: 0
    assert_select "input[type=checkbox][name='friend_membership[show_badge]'][checked]", count: 0
  end

  test "membership form defaults to Bronze and preserves explicitly selected tiers" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    get new_membership_order_path
    assert_select "input[name='friend_membership[tier]'][value=bronze][checked]"
    get new_membership_order_path(tier: "gold", from: "friends")
    assert_select "input[name='friend_membership[tier]'][value=gold][checked]"
    post create_membership_order_path, params: { friend_membership: { participant_id: "", tier: "silver" } }
    assert_response :unprocessable_entity
    assert_select "input[name='friend_membership[tier]'][value=silver][checked]"
  end

  test "membership preview uses current tier benefits and preserves a selected tier after errors" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    get new_membership_order_path(tier: "gold")
    assert_select "input[name='friend_membership[tier]'][value=gold][checked]"
    assert_select "[data-membership-benefits-target=panel][data-tier=gold] li", text: "1 × Private session with a pro playing or analysing (60 minutes)"
    assert_select "[data-membership-benefits-target=panel][data-tier=bronze] li", text: "2 × Welcome drink and Bossche Bol"
    post create_membership_order_path, params: { friend_membership: { participant_id: "", tier: "silver" } }
    assert_response :unprocessable_entity
    assert_select "input[name='friend_membership[tier]'][value=silver][checked]"
    assert_select "[data-membership-benefits-target=panel][data-tier=silver] li", text: "1 × Delicious BBQ (meat or veggie)"
  end
  test "Friends form cancel links return to the user's basket" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    [new_donation_order_path, new_membership_order_path].each do |path|
      get path
      assert_response :success
      assert_select "a[href=?]", order_path(from_friends_form: 1), text: "Cancel"
    end
  end

  test "donation and membership forms preselect the only participant" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:two)
    [new_donation_order_path, new_membership_order_path].each do |path|
      get path
      assert_response :success
      assert_select "select[name$='[participant_id]'] option[selected][value=?]", participants(:two).uuid
    end
  end

  test "forms select the oldest participant without a membership" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    [new_donation_order_path, new_membership_order_path].each do |path|
      get path
      assert_response :success
      assert_select "select[name$='[participant_id]'] option[selected][value=?]", users(:one).participants.order(:created_at, :id).first.uuid
    end
  end

  test "a selected participant is preserved when a form returns with errors" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    post create_donation_order_path, params: { donation: { participant_id: participants(:three).uuid, amount_option: "other", custom_amount: "" } }
    assert_response :unprocessable_entity
    assert_select "select[name='donation[participant_id]'] option[selected][value=?]", participants(:three).uuid
  end

  test "Friends page purchase forms cancel back to the information page" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    [new_donation_order_path(from: "friends"), new_membership_order_path(from: "friends")].each do |path|
      get path
      assert_response :success
      assert_select "a[href=?]", friends_path, text: "Cancel"
      assert_select "input[name=from][value=friends]", count: 1
    end
    [create_donation_order_path, create_membership_order_path].each do |path|
      post path, params: { from: "friends", donation: { participant_id: "", amount_option: "" }, friend_membership: { participant_id: "", tier: "" } }
      assert_response :unprocessable_entity
      assert_select "a[href=?]", friends_path, text: "Cancel"
    end
  end

  test "enabled users can create and remove a donation without an edit action" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    assert_difference ["Donation.count", "Product.count"], 1 do
      post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "other", custom_amount: "37", show_in_sponsor_list: "1" } }
    end
    assert_redirected_to order_path
    product = users(:one).orders.drafts.sole.products.find_by!(productable_type: "Donation")
    assert_equal 3_700, product.price_cents
    assert product.productable.show_in_sponsor_list?
    get order_path
    assert_response :success
    assert_select "a[title='Edit donation']", false
    assert_difference ["Donation.count", "Product.count"], -1 do
      delete remove_product_order_path(product_id: product.id)
    end
  end

  test "an invalid donation does not leave an empty draft" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    assert_no_difference ["Order.count", "Donation.count", "Product.count"] do
      post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "other", custom_amount: "0" } }
    end
    assert_response :unprocessable_entity
  end

  test "missing required donation fields explain what to fill in" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    post create_donation_order_path, params: { donation: { participant_id: "", amount_option: "" } }
    assert_response :unprocessable_entity
    assert_match "Choose a participant and a donation amount.", response.body

    post create_donation_order_path, params: { donation: { participant_id: "", amount_option: "other", custom_amount: "" } }
    assert_response :unprocessable_entity
    assert_match "Choose a participant and enter the other donation amount in euros.", response.body

    post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "other", custom_amount: "", show_in_sponsor_list: "1" } }
    assert_response :unprocessable_entity
    assert_match "Enter the other donation amount in euros", response.body
    assert_select "input[name='donation[amount_option]'][value='other'][checked]"
    assert_select "input[name='donation[show_in_sponsor_list]'][type='checkbox'][checked]"
  end

  test "missing required Friends fields explain what to fill in" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    post create_membership_order_path, params: { friend_membership: { participant_id: "", tier: "", show_badge: "1" } }
    assert_response :unprocessable_entity
    assert_match "Choose a participant and a Friends tier.", response.body
    assert_select "input[name='friend_membership[show_badge]'][type='checkbox'][checked]"
  end

  test "changing a draft membership requires removal and recreation" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    attrs = { participant_id: participants(:one).uuid, tier: "white", show_badge: "1" }
    post create_membership_order_path, params: { friend_membership: attrs }
    assert_redirected_to order_path
    order = users(:one).orders.drafts.sole
    original = order.products.find_by!(productable_type: "FriendMembership")

    post create_membership_order_path, params: { friend_membership: attrs.merge(tier: "gold") }
    assert_response :unprocessable_entity
    assert_equal 1, order.products.where(productable_type: "FriendMembership").count

    delete remove_product_order_path(product_id: original.id)
    assert_redirected_to order_path
    post create_membership_order_path, params: { friend_membership: attrs.merge(tier: "gold", show_badge: "0") }
    assert_redirected_to order_path
    replacement = order.products.find_by!(productable_type: "FriendMembership").productable
    assert_equal "gold", replacement.tier
    assert_not replacement.show_badge?
  end

  test "user checkout requires confirmation of the displayed membership versions" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    order = users(:one).draft_order!
    membership = FriendMembership.create!(participant: participants(:one), tier: "white")
    order.products.create!(productable: membership)
    original_simulation = Rails.application.config.x.payments.simulate_mollie
    Rails.application.config.x.payments.simulate_mollie = true

    get order_path
    assert_response :success
    assert_select "form[action='#{submit_order_path}'] input[name='confirmed_benefits_versions[#{membership.id}]'][value='v1']", minimum: 2

    [{}, { membership.id.to_s => "v0" }, { "999999" => "v1" }].each do |versions|
      post submit_order_path, params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: versions, simulate_status: "paid" }
      assert_redirected_to order_path
      assert_match "Friends benefits changed", flash[:alert]
      assert order.reload.draft?
      assert_empty order.payments
    end

    membership.update_column(:benefits_version, "v0")
    post submit_order_path, params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: { membership.id.to_s => "v0" }, simulate_status: "paid" }
    assert_redirected_to order_path
    assert_match "Friends benefits changed", flash[:alert]
    assert_equal "v1", membership.reload.benefits_version
    assert order.reload.draft?

    post submit_order_path, params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: { membership.id.to_s => "v1" }, simulate_status: "paid" }
    assert order.reload.submitted?
    assert order.payments.sole.paid?
  ensure
    Rails.application.config.x.payments.simulate_mollie = original_simulation
  end

  test "admin checkout requires confirmation of the displayed membership versions" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:admin)
    order = users(:one).draft_order!
    membership = FriendMembership.create!(participant: participants(:one), tier: "white")
    order.products.create!(productable: membership)

    get edit_admin_order_path(order)
    assert_response :success
    assert_select "form[action='#{submit_admin_order_path(order)}'] input[name='confirmed_benefits_versions[#{membership.id}]'][value='v1']"

    [{}, { membership.id.to_s => "v0" }, { "999999" => "v1" }].each do |versions|
      patch submit_admin_order_path(order), params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: versions }
      assert_redirected_to edit_admin_order_path(order)
      assert_match "Friends benefits changed", flash[:alert]
      assert order.reload.draft?
      assert_empty order.payments
    end

    membership.update_column(:benefits_version, "v0")
    patch submit_admin_order_path(order), params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: { membership.id.to_s => "v0" } }
    assert_redirected_to edit_admin_order_path(order)
    assert_match "Friends benefits changed", flash[:alert]
    assert_equal "v1", membership.reload.benefits_version
    assert order.reload.draft?

    patch submit_admin_order_path(order), params: { confirmed_total_cents: order.total_cents, confirmed_benefits_versions: { membership.id.to_s => "v1" } }
    assert_redirected_to new_admin_order_payment_path(order)
    assert order.reload.draft?
  end

  test "user can review each draft membership from a benefits change alert" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    order = users(:one).draft_order!
    white = FriendMembership.create!(participant: participants(:one), tier: "white")
    gold = FriendMembership.create!(participant: participants(:three), tier: "gold")
    [white, gold].each { |membership| order.products.create!(productable: membership) }

    post submit_order_path, params: { confirmed_total_cents: order.total_cents }
    follow_redirect!
    assert_select "[role='alert'] a[href='#{friend_membership_path(white, anchor: 'benefits')}']", text: /White benefits/
    assert_select "[role='alert'] a[href='#{friend_membership_path(gold, anchor: 'benefits')}']", text: /Gold benefits/
    assert_select "a[href='#{friend_membership_path(white)}']", text: "White Friends membership"

    get friend_membership_path(white)
    assert_response :success
    assert_select "a[href='#{order_path}']", text: "Back to shopping basket"
    assert_select "#benefits li", text: "1 × Welcome drink and Bossche Bol"
    assert_select "#benefits li", text: "1 × Official sticker set"

    get friend_membership_path(gold)
    assert_select "#benefits li", text: "1 × Private session with a pro playing or analysing (60 minutes)"

    white.update_column(:benefits_version, "v0")
    get order_path
    assert_select "[role='status'] a[href='#{friend_membership_path(white, anchor: 'benefits')}']", text: /White benefits/

    sign_out users(:one)
    sign_in users(:two)
    get friend_membership_path(white)
    assert_response :not_found
  end

  test "admin can review draft membership benefits from alert and refresh notice" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:admin)
    order = users(:one).draft_order!
    membership = FriendMembership.create!(participant: participants(:one), tier: "bronze")
    order.products.create!(productable: membership)

    patch submit_admin_order_path(order), params: { confirmed_total_cents: order.total_cents }
    follow_redirect!
    assert_select "[role='alert'] a[href='#{admin_friend_membership_path(membership, anchor: 'benefits')}']", text: /Bronze benefits/
    assert_select "a[href='#{admin_friend_membership_path(membership)}']", text: "Bronze Friends membership"

    get admin_friend_membership_path(membership)
    assert_response :success
    assert_select "a[href='#{edit_admin_order_path(order)}']", text: "Back to shopping basket"
    assert_select "#benefits li", text: "2 × Welcome drink and Bossche Bol"

    membership.update_column(:benefits_version, "v0")
    get edit_admin_order_path(order)
    assert_select "[role='status'] a[href='#{admin_friend_membership_path(membership, anchor: 'benefits')}']", text: /Bronze benefits/
  end

  test "disabled admins can preview only their own draft and cannot submit it" do
    ENV.delete("FRIENDS_ENABLED")
    admin = users(:admin)
    participant = participants(:one).dup
    participant.assign_attributes(user: admin, email: admin.email, uuid: SecureRandom.uuid, egd_pin: nil)
    participant.save!
    own_order = admin.draft_order!
    other_order = users(:one).draft_order!
    sign_in admin

    get new_membership_admin_order_path(other_order)
    assert_response :not_found
    get new_membership_admin_order_path(own_order)
    assert_response :success
    assert_match "Admin preview only", response.body
    assert_select "a[href=?]", edit_admin_order_path(own_order), text: "Cancel"
    get new_donation_admin_order_path(own_order)
    assert_response :success
    assert_select "a[href=?]", edit_admin_order_path(own_order), text: "Cancel"

    post create_membership_admin_order_path(own_order), params: {
      friend_membership: { participant_id: participant.uuid, tier: "white", show_badge: "1" }
    }
    assert_redirected_to edit_admin_order_path(own_order)
    assert_equal 5_000, own_order.products.find_by!(productable_type: "FriendMembership").price_cents
    get edit_admin_order_path(own_order)
    assert_match "Admin preview only. Submission and payment are disabled until Friends features are enabled.", response.body
    patch submit_admin_order_path(own_order), params: { confirmed_total_cents: own_order.total_cents }
    assert own_order.reload.draft?
  end

  test "admins may correct recognition but cannot change a purchased tier" do
    ENV["FRIENDS_ENABLED"] = "true"
    participant = participants(:one)
    order = participant.user.draft_order!
    membership = FriendMembership.create!(participant: participant, tier: "bronze")
    order.products.create!(productable: membership)
    order.update_column(:status, "submitted")
    original_amount = order.total_cents
    sign_in users(:admin)
    patch friend_membership_recognition_admin_participant_path(participant, membership_id: membership.id), params: {
      friend_membership: { show_badge: "1", show_in_sponsor_list: "1", tier: "gold" }
    }
    assert_redirected_to admin_friend_membership_path(membership)
    assert membership.reload.show_badge?
    assert membership.show_in_sponsor_list?
    assert_equal "bronze", membership.tier
    assert_equal original_amount, order.reload.total_cents
    assert membership.versions.exists?
  end

  test "a regular user cannot correct recognition" do
    membership = FriendMembership.create!(participant: participants(:one), tier: "white")
    sign_in users(:one)
    patch friend_membership_recognition_admin_participant_path(participants(:one), membership_id: membership.id), params: {
      friend_membership: { show_badge: "1" }
    }
    assert_not membership.reload.show_badge?
  end

  test "Admin manual payment supports a donation Order only while Friends is enabled" do
    ENV["FRIENDS_ENABLED"] = "true"
    order = users(:one).draft_order!
    order.products.create!(productable: Donation.create!(participant: participants(:one)), price_cents: 2_000)
    order.update_column(:status, "submitted")
    sign_in users(:admin)

    ENV.delete("FRIENDS_ENABLED")
    post admin_order_payments_path(order), params: { confirmed_total_cents: 2_000, payment: {
      description: "Cash donation", payment_method: "cash", payment_date: Date.current
    } }
    assert_response :unprocessable_entity
    assert_empty order.payments

    ENV["FRIENDS_ENABLED"] = "true"
    post admin_order_payments_path(order), params: { confirmed_total_cents: 2_000, payment: {
      description: "Cash donation", payment_method: "cash", payment_date: Date.current
    } }
    assert_redirected_to admin_order_path(order)
    assert_equal 2_000, order.payments.completed.sole.amount_cents
  end
  test "custom donations require positive whole euros" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    %w[0 -5 25.50 25,50 1e2 abc].each do |amount|
      assert_no_difference ["Order.count", "Donation.count", "Product.count"] do
        post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "other", custom_amount: amount } }
      end
      assert_response :unprocessable_entity
      assert_match "positive whole euro amount", response.body
    end
  end

  test "explicit participant overrides the default and blank selection survives errors" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    [new_donation_order_path, new_membership_order_path].each do |path|
      get path, params: { participant_id: participants(:three).uuid }
      assert_select "select[name$='[participant_id]'] option[selected][value=?]", participants(:three).uuid
    end
    post create_membership_order_path, params: { friend_membership: { participant_id: "", tier: "bronze" } }
    assert_select "select[name='friend_membership[participant_id]'] option[selected][value='']"
  end

  test "donations select the oldest participant regardless of memberships" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    people = users(:one).participants.order(:created_at, :id).to_a
    FriendMembership.create!(participant: people.first, tier: "white")

    get new_donation_order_path
    assert_select "select[name='donation[participant_id]'] option[selected][value=?]", people.first.uuid
    get new_membership_order_path
    assert_select "select[name='friend_membership[participant_id]'] option[selected][value=?]", people.second.uuid

    people.drop(1).each { |person| FriendMembership.create!(participant: person, tier: "white") }
    get new_donation_order_path
    assert_select "select[name='donation[participant_id]'] option[selected][value=?]", people.first.uuid
    get new_membership_order_path
    assert_select "select[name='friend_membership[participant_id]'] option[selected][value!='']", count: 0
  end

  test "recognition controls are square and custom donation uses a numeric text input" do
    ENV["FRIENDS_ENABLED"] = "true"
    sign_in users(:one)
    get new_membership_order_path
    assert_select "input[type=checkbox][name='friend_membership[show_badge]'].rounded-sm"
    assert_select "input[type=checkbox][name='friend_membership[show_in_sponsor_list]'].rounded-sm"
    get new_donation_order_path
    assert_select "input[type=checkbox][name='donation[show_in_sponsor_list]'].rounded-sm"
    assert_select "input[type=text][name='donation[custom_amount]'][inputmode=numeric]"
  end
end
