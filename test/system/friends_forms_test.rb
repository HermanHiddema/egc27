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

  test "basket groups product actions above vertically ordered sections" do
    page.current_window.resize_to(1400, 1000)
    visit new_admin_order_path
    headings = all("[data-basket-content] h2").map(&:text)
    assert_operator headings.index("Participant tickets"), :<, headings.index("Hostel bookings")
    assert_operator headings.index("Hostel bookings"), :<, headings.index("Donations")
    assert_operator headings.index("Donations"), :<, headings.index("Friends memberships")
    cards = all("[data-friends-basket-sections] > section")
    assert_equal 2, cards.size
    positions = cards.map { |card| card.evaluate_script("this.getBoundingClientRect().toJSON()") }
    assert_operator positions[1]["top"], :>=, positions[0]["bottom"]
    assert_selector "[data-basket-add-actions] form, [data-basket-add-actions] a", count: 4
    assert_operator find("[data-basket-add-actions]").evaluate_script("this.getBoundingClientRect().bottom"), :<=, positions[0]["top"]

    page.current_window.resize_to(390, 844)
    visit new_admin_order_path
    cards = all("[data-friends-basket-sections] > section")
    positions = cards.map { |card| card.evaluate_script("this.getBoundingClientRect().toJSON()") }
    assert_operator positions[1]["top"], :>=, positions[0]["bottom"]
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  test "basket actions stay visible while scrolling on mobile" do
    page.current_window.resize_to(390, 844)
    visit new_admin_order_path
    page.execute_script("window.scrollTo(0, 650)")
    page.evaluate_async_script("const done = arguments[arguments.length - 1]; setTimeout(done, 400)")
    position = find("[data-basket-add-actions]").evaluate_script("this.getBoundingClientRect().toJSON()")
    assert_operator position["top"], :>=, 48
    assert_in_delta 48, position["top"], 3
    assert_operator position["bottom"], :<, page.evaluate_script("window.innerHeight")
  ensure
    page.current_window.resize_to(1400, 1400)
  end


end
