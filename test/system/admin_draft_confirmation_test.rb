require "application_system_test_case"

class AdminDraftConfirmationTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    Warden.test_mode!
    login_as users(:admin), scope: :user
    @participant = participants(:one).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.user = users(:admin)
    @participant.email = users(:admin).email
    @participant.save!
    @order = @participant.draft_ticket.order
    visit edit_admin_order_path(@order)
    page.execute_script("localStorage.removeItem('admin-draft-confirmation:empty'); localStorage.removeItem('admin-draft-confirmation:delete')")
  end

  teardown do
    Warden.test_reset!
  end

  test "both confirmations use the requested text and remember opt outs separately" do
    click_button "Remove all"
    within "#basket-confirmation-dialog[open]" do
      assert_text "Empty your shopping basket? Participants will stay registered and can be paid for in a future order."
      check "Don't show this message again"
      click_button "Cancel"
    end
    assert_equal 1, @order.products.count
    click_button "Remove all"
    within "#basket-confirmation-dialog[open]" do
      assert_unchecked_field "Don't show this message again"
      check "Don't show this message again"
      click_button "OK"
    end
    assert_text "Your shopping basket is empty."
    assert_empty @order.products.reload
    @participant.add_ticket_to_draft_order!
    visit edit_admin_order_path(@order)
    click_button "Remove all"
    assert_text "Your shopping basket is empty."
    assert_no_selector "#basket-confirmation-dialog[open]"
    click_button "Delete draft Order"
    within "#basket-confirmation-dialog[open]" do
      assert_text "Delete draft order ##{@order.id} and its provisional tickets and other products? Participants will stay registered. A new draft Order can then be created for this user."
      assert_unchecked_field "Don't show this message again"
      click_button "Cancel"
    end
    assert Order.exists?(@order.id)
    page.execute_script("localStorage.removeItem('admin-draft-confirmation:empty'); localStorage.removeItem('admin-draft-confirmation:delete')")
  end
  test "draft deletion opt out is remembered on the order overview" do
    click_button "Delete draft Order"
    within "#basket-confirmation-dialog[open]" do
      check "Don't show this message again"
      click_button "OK"
    end
    assert_text "Draft Order deleted."
    assert_not Order.exists?(@order.id)
    next_order = users(:admin).orders.create!(status: "draft")
    visit admin_orders_path
    find("summary", text: "Orders still in draft").click
    within "form[action='#{discard_admin_order_path(next_order)}']" do
      click_button "Delete draft Order"
    end
    assert_no_selector "#basket-confirmation-dialog[open]"
    assert_text "Draft Order deleted."
    assert_not Order.exists?(next_order.id)
    page.execute_script("localStorage.removeItem('admin-draft-confirmation:delete')")
  end
end
