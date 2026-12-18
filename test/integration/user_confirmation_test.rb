require "test_helper"

class UserConfirmationTest < ActionDispatch::IntegrationTest
  def registration(participant_type: "player")
    post participants_path, params: { participant: {
      first_name: "Jane", last_name: "Doe", email: "confirmation@example.org",
      participant_type: participant_type, age_group: "18-49", country: "NL",
      club: "Utrecht", gender: "female", image_use_consent: false
    } }
    User.find_by!(email: "confirmation@example.org")
  end

  test "a new player reaches the basket after setting a password" do
    user = registration
    participant = user.participants.sole
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    assert_redirected_to edit_user_registration_path

    patch user_registration_path, params: { user: { password: "short", password_confirmation: "short" } }
    assert_response :unprocessable_entity

    patch user_registration_path, params: { user: { password: "newpassword123", password_confirmation: "newpassword123" } }
    assert_redirected_to order_path
    assert user.reload.valid_password?("newpassword123")
    follow_redirect!
    assert_select "h1", "My shopping basket"
    assert_match "#{participant.first_name} #{participant.last_name}", response.body
    assert participant.reload.draft_ticket.present?
  end

  test "a new player reaches the basket after skipping a password" do
    user = registration
    participant = user.participants.sole
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }

    post skip_user_password_path

    assert_redirected_to order_path
    follow_redirect!
    assert_match "#{participant.first_name} #{participant.last_name}", response.body
    assert_match "magic link", response.body
    assert_not user.reload.password_set?
  end

  test "a visitor who skips password setup continues to their registration" do
    user = registration(participant_type: "visitor")
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }

    post skip_user_password_path

    assert_redirected_to mine_participants_path
    follow_redirect!
    assert_redirected_to participant_path(user.participants.sole)
    assert_empty user.orders.drafts
  end

  test "registration confirmation verifies the user, signs them in, and cannot be reused" do
    user = registration
    participant = user.participants.first
    token = user.confirmation_token
    assert_not participant.confirmed?

    assert_difference "NewsletterSubscription.count", 1 do
      get user_confirmation_path, params: { confirmation_token: token }
    end
    assert_redirected_to edit_user_registration_path
    assert user.reload.confirmed?
    assert participant.reload.confirmed?
    get edit_user_registration_path
    assert_response :success

    sign_out user
    get user_confirmation_path, params: { confirmation_token: token }
    assert_not response.redirect?
    assert_match(/already confirmed|invalid/i, response.body)
  end

  test "resending within the confirmation period starts a fresh two-week lifetime" do
    user = registration
    old_token = user.confirmation_token
    travel 1.week
    post resend_registration_confirmation_path(user.participants.first)
    new_token = user.reload.confirmation_token
    assert_not_equal old_token, new_token
    get user_confirmation_path, params: { confirmation_token: old_token }
    assert_not user.reload.confirmed?
    travel 1.week + 1.day
    get user_confirmation_path, params: { confirmation_token: new_token }
    assert user.reload.confirmed?
  end

  test "registration link expires after two weeks and a resend provides a usable link" do
    user = registration
    old_token = user.confirmation_token
    travel 2.weeks + 1.second do
      get user_confirmation_path, params: { confirmation_token: old_token }
      assert_not user.reload.confirmed?
      assert_match(/within 14 days/i, response.body)
      assert_select "input[name=\"user[email]\"][value=?]", user.email

      post resend_registration_confirmation_path(user.participants.first)
      assert_not_equal old_token, user.reload.confirmation_token
      get user_confirmation_path, params: { confirmation_token: old_token }
      assert_not user.reload.confirmed?
      get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
      assert user.reload.confirmed?
    end
  end
  test "a newly confirmed visitor sees the invitation once on their registration" do
    previous = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    user = registration(participant_type: "visitor")
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    post skip_user_password_path
    follow_redirect!
    follow_redirect!
    assert_select "dialog", text: /How about joining the Friends of DraGo/
    assert_select "input[name=participant_id][value=?]", user.participants.sole.uuid
    get participant_path(user.participants.sole)
    assert_select "dialog", text: /How about joining the Friends of DraGo/, count: 0
  ensure
    previous ? ENV["FRIENDS_ENABLED"] = previous : ENV.delete("FRIENDS_ENABLED")
  end

  test "visitor invitation honors opt out and persists dismissal" do
    previous = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    user = registration(participant_type: "visitor")
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    post skip_user_password_path
    follow_redirect!
    follow_redirect!
    post friends_prompt_order_path, params: { choice: "dismiss", opt_out: "1", visitor_prompt: "1", participant_id: user.participants.sole.uuid }
    assert_redirected_to participant_path(user.participants.sole)
    assert user.reload.friends_prompt_opted_out?
    follow_redirect!
    assert_select "dialog", text: /How about joining the Friends of DraGo/, count: 0
  ensure
    previous ? ENV["FRIENDS_ENABLED"] = previous : ENV.delete("FRIENDS_ENABLED")
  end

  test "visitor confirmation does not show the invitation when Friends is disabled" do
    previous = ENV.delete("FRIENDS_ENABLED")
    user = registration(participant_type: "visitor")
    get user_confirmation_path, params: { confirmation_token: user.confirmation_token }
    post skip_user_password_path
    follow_redirect!
    follow_redirect!
    assert_select "dialog", text: /How about joining the Friends of DraGo/, count: 0
  ensure
    previous ? ENV["FRIENDS_ENABLED"] = previous : ENV.delete("FRIENDS_ENABLED")
  end
end
