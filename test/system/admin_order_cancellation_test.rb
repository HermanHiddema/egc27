require "application_system_test_case"

class AdminOrderCancellationTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    Warden.test_mode!
    login_as users(:admin), scope: :user
  end

  teardown { Warden.test_reset! }

  test "the confirmation can dismiss or cancel the Order from its details" do
    order = orders(:three)
    visit admin_order_path(order)

    click_button "Cancel order"
    within "dialog[open]" do
      assert_text "Cancel Order #{order.id} containing 1 Participant ticket? Participant registrations will be kept."
      click_button "Do not cancel"
    end
    assert_no_selector "dialog[open]"
    assert_not order.reload.cancelled?

    click_button "Cancel order"
    find("dialog[open] button", text: "Do not cancel").send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_not order.reload.cancelled?

    click_button "Cancel order"
    within("dialog[open]") { click_button "OK" }
    assert_text "Order #{order.id} was cancelled."
    assert order.reload.cancelled?
  end

  test "the confirmation is centered on desktop and mobile" do
    visit admin_order_path(orders(:three))
    [[1400, 1000], [390, 844]].each do |width, height|
      page.current_window.resize_to(width, height)
      click_button "Cancel order"
      dialog = find("#order-cancellation-dialog[open]")
      position = dialog.evaluate_script(<<~JS)
        (() => {
          const box = this.getBoundingClientRect();
          return { x: box.left + box.width / 2 - document.documentElement.clientWidth / 2, y: box.top + box.height / 2 - document.documentElement.clientHeight / 2 };
        })()
      JS
      assert_in_delta 0, position["x"], 2
      assert_in_delta 0, position["y"], 2
      within(dialog) { click_button "Do not cancel" }
    end
  end

  test "the Orders overview uses the same confirmation" do
    order = orders(:three)
    visit admin_orders_path
    within "form[action='#{cancel_admin_order_path(order)}']" do
      click_button "Cancel order"
    end
    within "dialog[open]" do
      assert_text "Cancel Order #{order.id} containing 1 Participant ticket? Participant registrations will be kept."
      click_button "OK"
    end
    assert_text "Order #{order.id} was cancelled."
    assert order.reload.cancelled?
  end
end
