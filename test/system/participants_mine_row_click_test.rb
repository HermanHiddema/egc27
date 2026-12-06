require "application_system_test_case"

class ParticipantsMineRowClickTest < ApplicationSystemTestCase
  test "participant rows open their page from desktop and phone layouts" do
    visit new_user_session_path
    fill_in "user_email", with: users(:one).email
    fill_in "user_password", with: "password123"
    click_button "Sign in"
    assert_selector "button[aria-controls='user-menu']"

    visit mine_participants_path

    participant = participants(:one)
    participant_name = "#{participant.first_name} #{participant.last_name}"
    find_clickable_row(participant_name).find("td:nth-child(2)").click
    assert_current_path participant_path(participant), wait: 10

    visit mine_participants_path
    original_size = page.current_window.size
    page.current_window.resize_to(375, 812)

    participant = participants(:three)
    participant_name = "#{participant.first_name} #{participant.last_name}"
    find_clickable_row(participant_name).find("td:nth-child(3)").click
    assert_current_path participant_path(participant), wait: 10
  ensure
    page.current_window.resize_to(*original_size) if original_size
  end

  private

  def find_clickable_row(participant_name)
    find("tr.participant-row", text: participant_name) do |row|
      page.evaluate_script(
        "window.Stimulus.getControllerForElementAndIdentifier(arguments[0], 'clickable-row') !== null",
        row.native
      )
    end
  end
end
