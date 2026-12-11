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
end
