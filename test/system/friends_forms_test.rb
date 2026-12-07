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

  test "basket puts Donations and Friends side by side when there is room" do
    page.current_window.resize_to(1400, 1000)
    visit new_admin_order_path
    headings = all("[data-basket-content] h2").map(&:text)
    assert_operator headings.index("Participant tickets"), :<, headings.index("Hostel bookings")
    assert_operator headings.index("Hostel bookings"), :<, headings.index("Donations")
    assert_operator headings.index("Donations"), :<, headings.index("Friends memberships")
    cards = all("[data-friends-basket-sections] > section")
    assert_equal 2, cards.size
    positions = cards.map { |card| card.evaluate_script("this.getBoundingClientRect().toJSON()") }
    assert_in_delta positions[0]["top"], positions[1]["top"], 1
    assert_operator positions[1]["left"], :>, positions[0]["left"]

    page.current_window.resize_to(390, 844)
    positions = cards.map { |card| card.evaluate_script("this.getBoundingClientRect().toJSON()") }
    assert_operator positions[1]["top"], :>, positions[0]["bottom"]
  ensure
    page.current_window.resize_to(1400, 1400)
  end
end
