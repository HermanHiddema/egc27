require "test_helper"

class FriendsPromptsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    @user = users(:one)
    sign_in @user
  end

  teardown do
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "each basket visit shows the invitation even without a draft" do
    assert_empty @user.orders.drafts
    2.times do
      get order_path
      assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
      assert_select "meta[name=turbo-cache-control][content=no-cache]"
      assert_select "a[href=?][target=_blank][rel=?]", friends_path, "noopener noreferrer", text: "Learn more about Friends (opens in a new tab)"
      assert_select "a[href=?][target=_blank][rel=?]", friends_path, "noopener noreferrer", text: "Learn more about Donations (opens in a new tab)"
    end
    assert_empty @user.orders.drafts
  end

  test "basket groups all product actions above the product sections" do
    get order_path
    assert_select "[data-basket-add-actions]" do
      assert_select "a", text: "Add participant ticket"
      assert_select "a", text: "Add hostel booking"
      assert_select "a", text: "Add donation"
      assert_select "a", text: "Join Friends"
    end
    assert_equal ["Participant tickets", "Hostel bookings", "Donations", "Friends memberships"], css_select("[data-basket-product-sections] h2").map(&:text)
    assert_select "button[disabled]", text: "Pay now"
  end

  test "dismissal suppresses only the immediate redirect" do
    get order_path
    post friends_prompt_order_path, params: { choice: "dismiss" }
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    assert_not @user.reload.friends_prompt_opted_out?
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "both actions save opt out across sessions" do
    %w[show dismiss].each do |choice|
      @user.update!(friends_prompt_opted_out: false)
      post friends_prompt_order_path, params: { choice: choice, opt_out: "1" }
      assert @user.reload.friends_prompt_opted_out?
      sign_out @user
      sign_in @user
      get order_path
      assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    end
  end

  test "show me preselects the sole eligible ticket participant and explains memberships" do
    participant = participants(:one).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    get order_path
    assert_select "input[name=participant_id][value=?]", participant.uuid
    post friends_prompt_order_path, params: { choice: "show", participant_id: participant.uuid }
    follow_redirect!
    assert_select "select[name='friend_membership[participant_id]'] option[selected][value=?]", participant.uuid
    assert_select "a[href=?][target=_blank][rel=?]", friends_path, "noopener noreferrer", text: "Learn more about Friends (opens in a new tab)"
    assert_match "Friends memberships support EGC 2027", response.body
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "adding a membership suppresses the prompt only on the immediate return" do
    participant = participants(:one)
    post create_membership_order_path, params: { friend_membership: { participant_id: participant.uuid, tier: "white" } }
    assert_redirected_to order_path
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "adding a donation suppresses the prompt only on the immediate return" do
    post create_donation_order_path, params: { donation: { participant_id: participants(:one).uuid, amount_option: "20" } }
    assert_redirected_to order_path
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    assert_select "[role=alert]", text: "true", count: 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "donation form explains donations and returning suppresses only one invitation" do
    get new_donation_order_path
    assert_select "a[href=?][target=_blank][rel=?]", friends_path, "noopener noreferrer", text: "Learn more about Donations (opens in a new tab)"
    assert_match "Donations support EGC 2027", response.body
    assert_select "[role=alert]", text: "true", count: 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "canceling a Friends form suppresses the prompt even if another request intervened" do
    get new_membership_order_path
    get friends_path
    get order_path(from_friends_form: 1)
    assert_redirected_to order_path
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "prefetching a Friends form does not suppress the next invitation" do
    get new_membership_order_path, headers: { "X-Sec-Purpose" => "prefetch" }
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "removing a ticket suppresses the prompt for the immediate return" do
    participant = participants(:one).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    delete remove_product_order_path(product_id: participant.draft_ticket.product.id)
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "removing a hostel booking suppresses the prompt for the immediate return" do
    booking = @user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26), double_rooms: 1)
    delete hostel_booking_path(booking)
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "emptying the basket suppresses the prompt for the immediate return" do
    participant = participants(:one).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    delete empty_order_path
    follow_redirect!
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "feature flag disables the prompt including for admins" do
    ENV.delete("FRIENDS_ENABLED")
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    sign_out @user
    sign_in users(:admin)
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    ENV["FRIENDS_ENABLED"] = "true"
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "confirmation in another session leads to a basket invitation" do
    sign_out @user
    post participants_path, params: { participant: { first_name: "New", last_name: "User", email: "new-friend@example.org",
      participant_type: "player", age_group: "18-49", country: "NL", club: "Go club", rank: 27,
      gender: "female", image_use_consent: true, attendance_option: "weekend_only" } }
    user = User.find_by!(email: "new-friend@example.org")
    assert_redirected_to participant_path(user.participants.sole)
    follow_redirect!
    assert_match "Please check your email", response.body
    other = open_session
    other.get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    other.post skip_user_password_path
    assert_equal order_path, URI(other.response.location).path
    other.get order_path
    assert_includes other.response.body, "friends-prompt-title"
  end
end
