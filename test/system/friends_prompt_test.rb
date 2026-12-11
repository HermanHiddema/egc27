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
    @ticket = @participant.draft_ticket
    @ticket.update!(friends_prompt_pending: true)
    login_as users(:one), scope: :user
  end

  teardown do
    Warden.test_reset!
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "escape dismisses the invitation and it does not return on refresh" do
    visit order_path
    assert_selector "dialog[open]", text: "How about joining the Friends of DraGo?"
    find("dialog[open]").send_keys(:escape)
    assert_no_selector "dialog[open]"
    refresh
    assert_no_selector "dialog[open]"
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
      @ticket.reload.update!(friends_prompt_pending: true)
      index.zero? ? visit(order_path) : page.refresh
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
  test "hovering the basket icon still shows the pending invitation" do
    visit root_path
    link = find("a[title='Shopping basket']", visible: true)
    assert_equal "false", link["data-turbo-prefetch"]
    hover_then_click_basket(link)
  end

  test "hovering My basket in the user menu still shows the pending invitation" do
    visit root_path
    find("button[aria-controls='user-menu']").click
    link = find("#user-menu a", text: "My basket")
    assert_equal "false", link["data-turbo-prefetch"]
    hover_then_click_basket(link)
  end

  test "other basket links also preserve the invitation after hover" do
    visit submitted_orders_path
    link = find("main a", text: "My basket")
    hover_then_click_basket(link)
  end

  private

  def hover_then_click_basket(link)
    link.hover
    # Turbo waits 100ms before starting its prefetch.
    page.evaluate_async_script("const done = arguments[arguments.length - 1]; setTimeout(done, 400)")
    assert @ticket.reload.friends_prompt_pending?
    link.click
    assert_selector "dialog[open]", text: "How about joining the Friends of DraGo?"
    assert_not @ticket.reload.friends_prompt_pending?
  end

end
