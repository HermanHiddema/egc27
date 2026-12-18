require "test_helper"

class CalendarEventsAuthorizationTest < ActionDispatch::IntegrationTest
  test "unauthenticated user can view schedule" do
    get schedule_path
    assert_response :success
    assert_match "Tournament Schedule", response.body
    assert_match "Sat, 24 Jul 2027", response.body
    assert_match "Sat, 07 Aug 2027", response.body
  end

  test "obsolete month calendar route is removed" do
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/calendar", method: :get)
    end
  end

  test "schedule renders event color" do
    calendar_event = CalendarEvent.create!(
      title: "Color Check",
      starts_at: Time.zone.parse("2027-07-24 10:00"),
      ends_at: Time.zone.parse("2027-07-24 11:00"),
      color: "#93c5fd"
    )

    get schedule_path

    assert_response :success
    assert_match "background-color: #93c5fd;", response.body
    assert_select "a[href='#{edit_calendar_event_path(calendar_event)}']", count: 0
  end

  test "regular user cannot click schedule events to edit" do
    devise_sign_in users(:one)
    calendar_event = CalendarEvent.create!(
      title: "Schedule Access Check",
      starts_at: Time.zone.parse("2027-07-24 12:00"),
      ends_at: Time.zone.parse("2027-07-24 13:00"),
      color: "#93c5fd"
    )

    get schedule_path

    assert_response :success
    assert_select "a[href='#{edit_calendar_event_path(calendar_event)}']", count: 0
  end

  test "editor can click schedule events to edit" do
    devise_sign_in users(:editor)
    calendar_event = CalendarEvent.create!(
      title: "Editor Schedule Access",
      starts_at: Time.zone.parse("2027-07-24 14:00"),
      ends_at: Time.zone.parse("2027-07-24 15:00"),
      color: "#93c5fd"
    )

    get schedule_path

    assert_response :success
    assert_select "a[href='#{edit_calendar_event_path(calendar_event, date: "2027-07-24")}']", count: 2
  end

  test "regular user cannot access new calendar event" do
    devise_sign_in users(:one)
    get new_calendar_event_path
    assert_redirected_to root_path
  end

  test "regular user cannot create calendar event" do
    devise_sign_in users(:one)
    assert_no_difference "CalendarEvent.count" do
      post calendar_events_path, params: {
        calendar_event: {
          title: "Test Event",
          starts_at: "2026-08-01 10:00",
          ends_at: "2026-08-01 11:00"
        }
      }
    end
    assert_redirected_to root_path
  end

  test "regular user cannot edit calendar event" do
    devise_sign_in users(:one)
    get edit_calendar_event_path(calendar_events(:one))
    assert_redirected_to root_path
  end

  test "regular user cannot update calendar event" do
    devise_sign_in users(:one)
    patch calendar_event_path(calendar_events(:one)), params: {
      calendar_event: { title: "Changed" }
    }
    assert_redirected_to root_path
    assert_equal calendar_events(:one).title, calendar_events(:one).reload.title
  end

  test "regular user cannot destroy calendar event" do
    devise_sign_in users(:one)
    assert_no_difference "CalendarEvent.count" do
      delete calendar_event_path(calendar_events(:one))
    end
    assert_redirected_to root_path
    assert CalendarEvent.exists?(calendar_events(:one).id)
  end

  test "regular user does not see calendar event management buttons" do
    devise_sign_in users(:one)

    calendar_event_date = calendar_events(:one).starts_at.to_date
    [
      day_calendar_events_path(date: calendar_event_date),
      week_calendar_events_path(date: calendar_event_date),
      schedule_path,
      two_weeks_calendar_events_path(date: calendar_event_date),
      three_weeks_calendar_events_path(date: calendar_event_date),
      list_calendar_events_path(from: calendar_event_date.beginning_of_month, to: calendar_event_date.end_of_month)
    ].each do |path|
      get path
      assert_response :success
      assert_select "a", text: "New Event", count: 0
    end

    get calendar_event_path(calendar_events(:one))
    assert_response :success
    assert_select "a", text: "Edit", count: 0
    assert_select "button", text: "Delete", count: 0
  end

  test "editor sees calendar create and edit buttons but not delete" do
    devise_sign_in users(:editor)

    calendar_event_date = calendar_events(:one).starts_at.to_date
    [
      day_calendar_events_path(date: calendar_event_date),
      week_calendar_events_path(date: calendar_event_date),
      schedule_path,
      two_weeks_calendar_events_path(date: calendar_event_date),
      three_weeks_calendar_events_path(date: calendar_event_date),
      list_calendar_events_path(from: calendar_event_date.beginning_of_month, to: calendar_event_date.end_of_month)
    ].each do |path|
      get path
      assert_response :success
      assert_select "a[href='#{new_calendar_event_path}']", text: "New Event", count: 1
    end

    get calendar_event_path(calendar_events(:one))
    assert_response :success
    assert_select "a[href='#{edit_calendar_event_path(calendar_events(:one))}']", text: "Edit", count: 1
    assert_select "form[action='#{calendar_event_path(calendar_events(:one))}'] button", text: "Delete", count: 0
  end

  test "admin sees calendar event delete button" do
    devise_sign_in users(:admin)

    get calendar_event_path(calendar_events(:one))
    assert_response :success
    assert_select "a[href='#{edit_calendar_event_path(calendar_events(:one))}']", text: "Edit", count: 1
    assert_select "form[action='#{calendar_event_path(calendar_events(:one))}'] button", text: "Delete"
  end

  test "editor can access new calendar event" do
    devise_sign_in users(:editor)
    get new_calendar_event_path
    assert_response :success
  end

  test "editor can create calendar event" do
    devise_sign_in users(:editor)
    assert_difference "CalendarEvent.count", 1 do
      post calendar_events_path, params: {
        calendar_event: {
          title: "Test Event",
          starts_at: "2026-08-01 10:00",
          ends_at: "2026-08-01 11:00",
          color: "#86efac"
        }
      }
    end

    assert_equal "#86efac", CalendarEvent.order(:id).last.color
  end

  test "calendar event forms use European dates and reject invalid times" do
    devise_sign_in users(:editor)
    assert_difference "CalendarEvent.count", 1 do
      post calendar_events_path, params: {
        calendar_event: { title: "European calendar date", starts_at: "04/05/2027 10:15", ends_at: "04/05/2027 11:30" }
      }
    end
    event = CalendarEvent.order(:id).last
    assert_equal Time.zone.local(2027, 5, 4, 10, 15), event.starts_at
    get edit_calendar_event_path(event)
    assert_select "input[name='calendar_event[starts_at]'][value='04/05/2027 10:15']"
    assert_select "input[name='calendar_event[ends_at]'][placeholder='dd/mm/yyyy hh:mm']"
    assert_select "button[aria-label='Choose end date']"
    assert_select "button[aria-label='Choose end time']"

    patch calendar_event_path(event), params: { calendar_event: { ends_at: "04/05/2027 25:00" } }
    assert_response :unprocessable_entity
    assert_select "li", text: /must be a valid date and time in dd\/mm\/yyyy hh:mm format/
    assert_select "input[name='calendar_event[ends_at]'][value='04/05/2027 25:00']"
    assert_equal Time.zone.local(2027, 5, 4, 11, 30), event.reload.ends_at
  end

  test "editor can edit calendar event" do
    devise_sign_in users(:editor)
    get edit_calendar_event_path(calendar_events(:one))
    assert_response :success
    assert_select "form[action='#{calendar_event_path(calendar_events(:one))}'] button", text: "Delete Event", count: 0
  end

  test "editor can update calendar event and returns to schedule" do
    devise_sign_in users(:editor)

    patch calendar_event_path(calendar_events(:one)), params: {
      calendar_event: { title: "Changed by editor" }
    }

    assert_redirected_to schedule_path(date: calendar_events(:one).starts_at.to_date)
    assert_equal "Changed by editor", calendar_events(:one).reload.title
  end

  test "editor cannot destroy calendar event" do
    devise_sign_in users(:editor)
    assert_no_difference "CalendarEvent.count" do
      delete calendar_event_path(calendar_events(:one))
    end
    assert_redirected_to root_path
    assert CalendarEvent.exists?(calendar_events(:one).id)
  end

  test "admin can access new calendar event" do
    devise_sign_in users(:admin)
    get new_calendar_event_path
    assert_response :success
  end

  test "admin can edit calendar event" do
    devise_sign_in users(:admin)
    get edit_calendar_event_path(calendar_events(:one))
    assert_response :success
    assert_select "form[action='#{calendar_event_path(calendar_events(:one))}'] button", text: "Delete Event", count: 1
  end

  test "admin can destroy calendar event" do
    devise_sign_in users(:admin)
    assert_difference "CalendarEvent.count", -1 do
      delete calendar_event_path(calendar_events(:one))
    end
    assert_redirected_to schedule_path
    refute CalendarEvent.exists?(calendar_events(:one).id)
  end
end
