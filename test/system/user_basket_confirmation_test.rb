require "application_system_test_case"

class UserBasketConfirmationTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    @previous_flag = ENV["FRIENDS_ENABLED"]
    ENV.delete("FRIENDS_ENABLED")
    Warden.test_mode!
    @participant = participants(:one).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.draft_ticket.order
    login_as users(:one), scope: :user
  end

  teardown do
    Warden.test_reset!
    @previous_flag ? ENV["FRIENDS_ENABLED"] = @previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "empty basket uses the styled confirmation and respects cancel and confirm" do
    visit order_path
    click_button "Empty shopping basket"
    within "#basket-confirmation-dialog[open]" do
      assert_text "Empty your shopping basket? Participants will stay registered and can be paid for in a future order."
      assert_no_selector "input[type=checkbox]"
      click_button "Cancel"
    end
    assert_equal 1, @order.products.count
    click_button "Empty shopping basket"
    within "#basket-confirmation-dialog[open]" do
      click_button "OK"
    end
    assert_text "Your shopping basket is empty."
    assert_empty @order.products.reload
    assert Participant.exists?(@participant.id)
  end
end
