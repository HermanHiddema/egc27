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

  def register_player(name)
    post participants_path, params: { participant: { first_name: name, last_name: "Prompt", email: @user.email,
      participant_type: "player", age_group: "18-49", country: "NL", club: "Go club", rank: 27,
      gender: "female", image_use_consent: true, attendance_option: "weekend_only" } }
    Participant.find_by!(first_name: name, last_name: "Prompt")
  end

  test "registration displays a single invitation and later registrations can invite again" do
    participant = register_player("First")
    assert participant.draft_ticket.friends_prompt_pending?
    get order_path, headers: { "X-Sec-Purpose" => "prefetch" }
    assert participant.draft_ticket.reload.friends_prompt_pending?
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
    assert_select "input[name=participant_id][value=?]", participant.uuid
    assert_select "a[href=?][target=_blank]", friends_path, text: "Learn more about Donations"
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    register_player("Second")
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "multiple pending tickets produce one invitation without a participant selection" do
    register_player("First")
    register_player("Second")
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
    assert_select "input[name=participant_id][value]", 0
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
  end

  test "both actions save opt out and show preserves selected participant" do
    participant = register_player("First")
    get order_path
    post friends_prompt_order_path, params: { choice: "show", opt_out: "1", participant_id: participant.uuid }
    assert @user.reload.friends_prompt_opted_out?
    assert_redirected_to new_membership_order_path(participant_id: participant.uuid)
    follow_redirect!
    assert_select "select[name='friend_membership[participant_id]'] option[selected][value=?]", participant.uuid
    register_player("Second")
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    @user.update!(friends_prompt_opted_out: false)
    post friends_prompt_order_path, params: { choice: "dismiss", opt_out: "1" }
    assert @user.reload.friends_prompt_opted_out?
  end

  test "disabled Friends does not queue invitations" do
    ENV.delete("FRIENDS_ENABLED")
    participant = register_player("First")
    assert_not participant.draft_ticket.friends_prompt_pending?
    ENV["FRIENDS_ENABLED"] = "true"
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
  end

  test "a draft membership suppresses an invitation" do
    participant = register_player("First")
    post create_membership_order_path, params: { friend_membership: { participant_id: participant.uuid, tier: "bronze" } }
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
  end
  test "ticket added for an existing participant queues an invitation" do
    participant = register_player("First")
    participant.draft_ticket.order.destroy!
    post add_participant_order_path, params: { participant_id: participant.uuid }
    assert participant.draft_ticket.friends_prompt_pending?
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
    assert_equal "draft", @user.orders.drafts.sole.status
    assert_empty @user.orders.drafts.sole.payments
  end

  test "registration confirmation in another session retains the invitation" do
    sign_out @user
    post participants_path, params: { participant: { first_name: "New", last_name: "User", email: "new-friend@example.org",
      participant_type: "player", age_group: "18-49", country: "NL", club: "Go club", rank: 27,
      gender: "female", image_use_consent: true, attendance_option: "weekend_only" } }
    user = User.find_by!(email: "new-friend@example.org")
    assert_redirected_to participant_path(user.participants.sole)
    follow_redirect!
    assert_select "h1", "Registration Received"
    assert_match "Please check your email", response.body
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
    assert user.participants.sole.draft_ticket.friends_prompt_pending?
    other = open_session
    other.get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    other.post skip_user_password_path
    assert_equal order_path, URI(other.response.location).path
    other.get order_path
    assert_includes other.response.body, "friends-prompt-title"
    other.get order_path
    assert_not_includes other.response.body, "friends-prompt-title"
  end

  test "dismissal without opt out allows future invitations" do
    register_player("First")
    get order_path
    post friends_prompt_order_path, params: { choice: "dismiss" }
    assert_not @user.reload.friends_prompt_opted_out?
    register_player("Second")
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 1
  end

  test "admin registration does not queue a promotional invitation" do
    sign_out @user
    @user = users(:admin)
    sign_in @user
    participant = register_player("AdminRegistration")
    assert_not participant.draft_ticket.friends_prompt_pending?
    get order_path
    assert_select "dialog[aria-labelledby=friends-prompt-title]", 0
  end
end
