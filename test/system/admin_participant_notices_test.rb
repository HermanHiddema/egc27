require "application_system_test_case"

class AdminParticipantNoticesTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    Warden.test_mode!
    login_as users(:admin), scope: :user
  end

  teardown { Warden.test_reset! }

  test "notice cell opens and closes without navigating and supports keyboard" do
    visit admin_participants_path(name: "Alice Smith")
    find("td[data-notice-cell] summary").click
    assert_selector "td[data-notice-cell] details[open]"
    find("td[data-notice-cell] [data-notice-cell-target=preview]").click
    assert_no_selector "td[data-notice-cell] details[open]"
    find("td[data-notice-cell] summary").send_keys(:enter)
    assert_selector "td[data-notice-cell] details[open]"
    assert_current_path admin_participants_path(name: "Alice Smith")
  end
  test "notice arrow points up when open and can close the disclosure" do
    visit admin_participants_path(name: "Dave Pending")
    arrow = find("td[data-notice-cell] [data-notice-chevron]")
    assert_equal "none", page.evaluate_script("getComputedStyle(arguments[0]).rotate", arrow)
    arrow.click
    assert_selector "td[data-notice-cell] details[open]"
    assert_equal "180deg", page.evaluate_script("getComputedStyle(arguments[0]).rotate", arrow)
    arrow.click
    assert_no_selector "td[data-notice-cell] details[open]"
  end

test "expanded detail notices replace see all with see less" do
  participant = participants(:one)
  Participant.where.not(id: participant.id).limit(5).each do |other|
    other.update_columns(user_id: participant.user_id, admin_status: "canceled")
  end
  visit admin_participant_path(participant)
  find("#notices summary", text: "See all notices").click
  assert_no_text "See all notices"
  assert_selector "#notices details[open]"
  assert_selector "#notices h3", text: "Other Participants from the same User", count: 1
  click_on "See less"
  assert_text "See all notices"
  assert_no_selector "#notices details[open]"
end

test "see all appears only for truncated notices and opens details at the top" do
  participant = participants(:four)
  participant.user.update_column(:confirmed_at, nil)
  visit admin_participants_path(name: "Erin Brown")
  find("td[data-notice-cell] summary").click
  assert_no_link "See all"
  find("td[data-notice-cell] summary").click
  page.execute_script("document.querySelector('[data-notice-cell-target=preview]').style.maxHeight = '1px'")
  find("td[data-notice-cell] summary").click
  assert_link "See all"

  participant = participants(:one)
  Participant.where.not(id: participant.id).limit(5).each do |other|
    other.update_columns(user_id: participant.user_id, admin_status: "canceled")
  end
  visit admin_participants_path(name: "Alice Smith")
  find("td[data-notice-cell] summary").click
  click_link "See all"
  assert_current_path admin_participant_path(participant, name: "Alice Smith", expand_notices: "1")
  assert_selector "#notices details[open]"
  assert_equal 0, page.evaluate_script("window.scrollY")
end
end
