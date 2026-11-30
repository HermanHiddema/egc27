require "test_helper"

class AccountManagementTest < ActionDispatch::IntegrationTest
  test "regular user sees account links in username dropdown" do
    sign_in users(:one)

    get root_path
    assert_response :success
    assert_select "button[aria-controls='user-menu'][aria-expanded='false'][aria-haspopup='true'] span.header-user-name[title=?]", users(:one).display_name, text: users(:one).display_name
    assert_select "a", text: "Account"
    assert_select "a", text: "Admin", count: 0
    assert_select "a", text: "Users", count: 0
    assert_select "button.cursor-pointer", text: "Sign out"
  end

  test "admin sees admin link in username dropdown" do
    sign_in users(:admin)

    get root_path
    assert_response :success
    assert_select "button[aria-controls='user-menu'][aria-expanded='false'][aria-haspopup='true']", text: users(:admin).display_name
    assert_select "a[href='#{edit_user_registration_path}']", text: "Account"
    assert_select "a[href='#{dashboard_path}']", text: "Admin"
    assert_select "a", text: "Users", count: 0
    assert_select "button", text: "Sign out"
  end

  test "editor sees admin link in username dropdown" do
    sign_in users(:editor)

    get root_path
    assert_response :success
    assert_select "a[href='#{dashboard_path}']", text: "Admin"
  end

  test "account edit page labels password confirmation clearly" do
    sign_in users(:one)

    get edit_user_registration_path

    assert_response :success
    assert_select "label[for='user_password_confirmation']", text: "New password confirmation"
  end

  test "user can edit account page and update display name email and password" do
    sign_in users(:one)

    get edit_user_registration_path
    assert_response :success
    assert_select "button", text: /#{Regexp.escape(users(:one).display_name)}/
    assert_select "a", text: "Account"
    assert_select "h1", text: "Edit Account"
    assert_select "input[name='user[full_name]']"

    patch user_registration_path, params: {
      user: {
        full_name: "Updated Display Name",
        email: "updated@example.com",
        password: "newpassword123",
        password_confirmation: "newpassword123",
        current_password: "password123"
      }
    }

    assert_response :redirect
    updated_user = users(:one).reload
    assert_equal "Updated Display Name", updated_user.full_name
    assert_equal "updated@example.com", updated_user.unconfirmed_email
    assert updated_user.valid_password?("newpassword123")
  end

  test "password change retry requires the current password" do
    user = users(:one)
    sign_in user

    patch user_registration_path, params: {
      user: { password: "short", password_confirmation: "short", current_password: "password123" }
    }
    assert_response :unprocessable_entity
    assert_select "input[name='user[current_password]']", count: 1
    assert user.reload.valid_password?("password123")

    patch user_registration_path, params: {
      user: { password: "newpassword123", password_confirmation: "newpassword123" }
    }
    assert_response :unprocessable_entity
    assert_select "input[name='user[current_password]']", count: 1
    assert user.reload.valid_password?("password123")

    patch user_registration_path, params: {
      user: { password: "newpassword123", password_confirmation: "newpassword123", current_password: "password123" }
    }
    assert_response :redirect
    assert user.reload.valid_password?("newpassword123")
  end

  test "passwordless user can set an initial password without current password" do
    user = User.create!(
      email: "passwordless@example.com",
      full_name: "Passwordless User",
      skip_password_validation: true,
      confirmed_at: Time.current
    )

    devise_sign_in user

    get edit_user_registration_path
    assert_response :success
    assert_select "input[name='user[password]']"
    assert_select "input[name='user[password_confirmation]']"
    assert_select "input[name='user[current_password]']", count: 0
    assert_match "You do not have a password yet. Set one here to enable password sign-in.", response.body
    assert_select "p", text: "At least #{User.password_length.min} characters"

    patch user_registration_path, params: {
      user: { password: "short", password_confirmation: "short" }
    }
    assert_response :unprocessable_entity
    assert_select "input[name='user[current_password]']", count: 0
    assert_not user.reload.password_set?

    patch user_registration_path, params: {
      user: {
        password: "newpassword123",
        password_confirmation: "newpassword123"
      }
    }

    assert_response :redirect
    assert user.reload.valid_password?("newpassword123")
  end

  test "registration-flow user sees a skip button on the password page" do
    user = User.create!(
      email: "registered@example.com",
      full_name: "Registered User",
      skip_password_validation: true,
      confirmed_at: Time.current
    )
    Participant.create!(
      first_name: "Registered",
      last_name: "User",
      email: "registered@example.com",
      country: "NL",
      age_group: "18-49",
      participant_type: "player",
      gender: "female",
      image_use_consent: false,
      user: user
    )

    devise_sign_in user

    get edit_user_registration_path
    assert_response :success
    assert_select "form[action='#{skip_user_password_path}']"
  end

  test "invited user does not see a skip button on the password page" do
    user = User.create!(
      email: "invited@example.com",
      full_name: "Invited User",
      skip_password_validation: true,
      confirmed_at: Time.current
    )

    devise_sign_in user

    get edit_user_registration_path
    assert_response :success
    assert_select "form[action='#{skip_user_password_path}']", count: 0
  end

  test "skipping password setup redirects to my registrations with a flash" do
    user = User.create!(
      email: "skipper@example.com",
      full_name: "Skipper",
      skip_password_validation: true,
      confirmed_at: Time.current
    )

    devise_sign_in user

    post skip_user_password_path

    assert_redirected_to mine_participants_path
    follow_redirect!
    assert_match "magic link", response.body
    assert_not user.reload.password_set?
  end
end
