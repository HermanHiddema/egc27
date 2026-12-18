require "application_system_test_case"

class FriendsPromptTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    Warden.test_mode!
    @participant = participants(:one).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    login_as users(:one), scope: :user
  end

  teardown do
    Warden.test_reset!
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "refresh does not reopen the invitation" do
    visit order_path
    assert_selector "dialog[open]", text: "How about joining the Friends of DraGo?"
    find("dialog[open]").send_keys(:escape)
    assert_no_selector "dialog[open]"
    refresh
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "closing with opt out saves the preference" do
    visit order_path
    check "Don't show this again"
    find("button[aria-label='Close Friends invitation']").click
    assert_no_selector "dialog[open]"
    assert users(:one).reload.friends_prompt_opted_out?
  end
  test "invitation is centered on desktop and mobile" do
    [[1400, 1000], [390, 844]].each_with_index do |(width, height), index|
      page.current_window.resize_to(width, height)
      visit friends_path unless index.zero?
      visit order_path
      assert_selector "dialog[open]"
      position = page.evaluate_script(<<~JS)
        (() => {
          const box = document.querySelector("dialog[open]").getBoundingClientRect();
          return { x: box.left + box.width / 2 - document.documentElement.clientWidth / 2, y: box.top + box.height / 2 - document.documentElement.clientHeight / 2 };
        })()
      JS
      assert_in_delta 0, position["x"], 2
      assert_in_delta 0, position["y"], 2
      find("dialog[open]").send_keys(:escape)
    end
  end
  test "hovering the basket icon still shows the invitation" do
    visit root_path
    link = find("a[title='My shopping basket']", visible: true)
    assert_equal "false", link["data-turbo-prefetch"]
    hover_then_click_basket(link)
  end

  test "hovering My basket in the user menu still shows the invitation" do
    visit root_path
    find("button[aria-controls='user-menu']").click
    link = find("#user-menu a", text: "My basket")
    assert_equal "false", link["data-turbo-prefetch"]
    hover_then_click_basket(link)
  end

  test "other basket links also show the invitation after hover" do
    visit submitted_orders_path
    link = find("main a", text: "My basket")
    hover_then_click_basket(link)
  end

  test "dismissal stays closed on the current basket and returns on a later visit" do
    visit order_path
    click_button "No, thanks"
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "canceling the membership form suppresses only the immediate invitation" do
    visit order_path
    click_button "Show me"
    assert_text "Join Friends program"
    click_link "Cancel"
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "Friends page forms suppress a direct basket visit but not a later visit after cancel" do
    ["Join Friends", "Donate"].each do |link_text|
      visit friends_path
      within("main") { click_link link_text, exact_text: true }
      assert_selector "h1", text: (link_text == "Donate" ? "Add donation" : "Join Friends program")
      find("a[title='My shopping basket']", visible: true).click
      assert_current_path order_path
      assert_no_selector "dialog[open]"

      visit friends_path
      within("main") { click_link link_text, exact_text: true }
      assert_selector "h1", text: (link_text == "Donate" ? "Add donation" : "Join Friends program")
      click_link "Cancel"
      assert_current_path friends_path
      find("a[title='My shopping basket']", visible: true).click
      assert_selector "dialog[open]"
    end
  end

  test "browser history restores each Friends form without reopening the invitation" do
    ["Join Friends", "Add donation"].each do |link_text|
      visit friends_path
      assert_selector "main h1", text: "Support the EGC"
      visit order_path
      find("dialog[open]").send_keys(:escape)
      click_link link_text, exact_text: true
      click_link "Cancel"
      assert_current_path order_path
      assert_no_selector "dialog[open]"
      page.go_back
      assert_selector "main h1", text: (link_text == "Join Friends" ? "Join Friends program" : "Add donation")
      page.go_back
      assert_current_path order_path
      assert_selector "main h1", text: "My shopping basket"
      assert_no_selector "dialog[open]"
      visit friends_path
      assert_selector "main h1", text: "Support the EGC"
      visit order_path
      assert_selector "dialog[open]"
    end
  end

  test "adding a Bronze membership returns to the basket without reopening the prompt" do
    visit order_path
    click_button "Show me"
    assert_checked_field "Bronze"
    click_button "Join Friends"
    assert_text "Friends membership added to the shopping basket."
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "browser back from the membership form keeps the basket prompt closed" do
    visit order_path
    click_button "Show me"
    assert_text "Join Friends program"
    page.go_back
    assert_current_path order_path
    assert_text "My shopping basket"
    assert_no_selector "dialog[open]"
    refresh
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "adding a donation returns to the basket without reopening the prompt" do
    visit new_donation_order_path
    find("select[name='donation[participant_id]'] option[value='#{@participant.uuid}']").select_option
    choose "€20"
    click_button "Add donation"
    assert_text "Donation added to the shopping basket."
    assert_no_selector "dialog[open]"
    refresh
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "hovering the membership link before cancel still suppresses the prompt" do
    visit order_path
    find("dialog[open]").send_keys(:escape)
    link = find("main a", text: "Join Friends")
    link.hover
    page.evaluate_async_script("const done = arguments[arguments.length - 1]; setTimeout(done, 400)")
    link.click
    assert_text "Join Friends program"
    click_link "Cancel"
    assert_text "My shopping basket"
    assert_no_selector "dialog[open]"
  end

  test "removing a ticket does not reopen the prompt" do
    visit order_path
    find("dialog[open]").send_keys(:escape)
    accept_confirm { find("button[title='Remove participant ticket']").click }
    assert_text "Item removed from your shopping basket."
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  test "refreshing while the invitation is open keeps it closed" do
    visit order_path
    assert_selector "dialog[open]"
    refresh
    assert_no_selector "dialog[open]"
  end


  test "membership explanation in another tab does not reopen the prompt on browser back" do
    visit order_path
    click_button "Show me"
    assert_text "Join Friends program"
    check_form_tab_and_browser_back("Learn more about Friends (opens in a new tab)")
  end

  test "donation explanation in another tab does not reopen the prompt on browser back" do
    visit order_path
    find("dialog[open]").send_keys(:escape)
    click_link "Add donation"
    assert_text "Add donation"
    check_form_tab_and_browser_back("Learn more about Donations (opens in a new tab)")
  end

  private

  def check_form_tab_and_browser_back(link_text)
    original_window = page.current_window
    information_window = window_opened_by { click_link link_text }
    within_window(information_window) { assert_current_path friends_path }
    information_window.close
    switch_to_window(original_window)
    page.go_back
    assert_current_path order_path
    assert_text "My shopping basket"
    assert_no_selector "dialog[open]"
    visit friends_path
    visit order_path
    assert_selector "dialog[open]"
  end

  def hover_then_click_basket(link)
    link.hover
    # Turbo waits 100ms before starting its prefetch.
    page.evaluate_async_script("const done = arguments[arguments.length - 1]; setTimeout(done, 400)")
    link.click
    assert_selector "dialog[open]", text: "How about joining the Friends of DraGo?"
  end
end
