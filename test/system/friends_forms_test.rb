require "application_system_test_case"

class FriendsFormsTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    Warden.test_mode!
    login_as users(:admin), scope: :user
  end

  teardown { Warden.test_reset! }

  test "other amount is enabled only while the other option is selected" do
    visit new_donation_order_path
    assert_field "Other amount in euros", disabled: true
    choose "Other:"
    assert_field "Other amount in euros", disabled: false
    fill_in "Other amount in euros", with: "35"
    choose "€20"
    assert_field "Other amount in euros", disabled: true
    choose "Other:"
    assert_field "Other amount in euros", with: "35", disabled: false
  end

  test "Friends tiers and recognition controls can be selected" do
    visit new_membership_order_path
    find("label", text: "Bronze").click
    assert_selector "input[name='friend_membership[tier]'][value='bronze']:checked", visible: :all
    mark = find("#friend_membership_show_badge + svg", visible: :all)
    assert_equal "0", mark.style("opacity")["opacity"]
    check "Show my Friends badge"
    assert_checked_field "Show my Friends badge"
    assert_equal "1", mark.style("opacity")["opacity"]
    assert_text "After production deadlines, physical or printed materials can not be changed to reflect changes here"
  end
end
