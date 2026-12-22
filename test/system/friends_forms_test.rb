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

  test "custom donation amount accepts only digits" do
    visit new_donation_order_path
    choose "Other:"
    field = find_field("Other amount in euros")
    field.send_keys("12.00")
    assert_field "Other amount in euros", with: "1200"
    field.send_keys(:backspace, :backspace, "a", ",", "5")
    assert_field "Other amount in euros", with: "125"

    page.execute_script("arguments[0].value = '25.50'; arguments[0].dispatchEvent(new Event('input', { bubbles: true }))", field.native)
    assert_field "Other amount in euros", with: "125"
  end

  test "Friends tiers and recognition controls can be selected" do
    visit new_membership_order_path
    find("label", text: "Bronze").click
    assert_selector "input[name='friend_membership[tier]'][value='bronze']:checked", visible: :all
    mark = find("#friend_membership_show_badge + svg", visible: :all)
    assert_checked_field "Display online and on my physical conference badge"
    assert_equal "1", mark.style("opacity")["opacity"]
    uncheck "Display online and on my physical conference badge"
    assert_unchecked_field "Display online and on my physical conference badge"
    assert_equal "0", mark.style("opacity")["opacity"]
    check "Display online and on my physical conference badge"
    assert_checked_field "Display online and on my physical conference badge"
    assert_equal "1", mark.style("opacity")["opacity"]
    assert_text "After production deadlines, physical or printed materials can not be changed to reflect changes here"
  end

  test "tier selection updates the benefits shown on the membership form" do
    visit new_membership_order_path
    within "[data-membership-benefits-target=preview]" do
      assert_text "Bronze benefits"
      assert_text "2 × Welcome drink and Bossche Bol"
      assert_no_text "Gold benefits"
    end

    find("label", text: "Gold").click
    within "[data-membership-benefits-target=preview]" do
      assert_text "Gold benefits"
      assert_text "1 × Private session with a pro playing or analysing (60 minutes)"
      assert_no_text "Bronze benefits"
    end

    find("label", text: "Silver").click
    within "[data-membership-benefits-target=preview]" do
      assert_text "Silver benefits"
      assert_text "1 × Delicious BBQ (meat or veggie)"
      assert_no_text "Gold benefits"
    end
  end

  test "user basket has prominent separators between product types" do
    previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    user = users(:admin)
    first = participants(:one).dup
    first.uuid = SecureRandom.uuid
    first.egd_pin = nil
    first.user = user
    first.email = user.email
    first.save!
    second = first.dup
    second.uuid = SecureRandom.uuid
    second.save!
    order = first.draft_ticket.order
    user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26), double_rooms: 1)
    FriendsPurchaseService.add_donation!(order: order, participant: first, amount_cents: 2_000, actor: user)
    FriendsPurchaseService.add_membership!(order: order, participant: first, tier: "bronze", actor: user)
    visit order_path
    find("dialog[open]").send_keys(:escape)
    sections = all("[data-basket-product-sections] > section, [data-friends-basket-sections] > section")
    assert_equal ["Participant tickets", "Hostel bookings", "Donations", "Friends memberships"], sections.map { |section| section.find("h2").text }
    borders = sections.map { |section| section.evaluate_script("getComputedStyle(this).borderTopWidth") }
    # The Friends wrapper supplies the separator before its first section.
    assert_equal ["0px", "1px", "0px", "1px"], borders
    assert_equal "1px", find("[data-friends-basket-sections]").evaluate_script("getComputedStyle(this).borderTopWidth")
    item_border = sections.first.find("li", match: :first).evaluate_script("getComputedStyle(this).borderBottomColor")
    section_border = sections[1].evaluate_script("getComputedStyle(this).borderTopColor")
    assert_not_equal section_border, item_border
  ensure
    previous_flag ? ENV["FRIENDS_ENABLED"] = previous_flag : ENV.delete("FRIENDS_ENABLED")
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
