require "test_helper"
require_relative "../support/product_adjustment_records"

class ParticipantsControllerTest < ActionDispatch::IntegrationTest
  include ProductAdjustmentRecords
  test "participants index is publicly accessible" do
    get participants_path

    assert_response :success
  end

  test "participants index shows only confirmed participants" do
    get participants_path

    assert_response :success
    assert_match "Alice Smith", response.body
    assert_match "Bob Jones", response.body
    assert_no_match "Dave Pending", response.body
    assert_select "select[name='country'] option[value='NL']", text: "NL"
    assert_select "select[name='country'] option[value='DE']", text: "DE"
    assert_select "select[name='country'] option[value='BE']", count: 0
  end

  test "participants index excludes participants whose payment was fully charged back" do
    participants(:two).payments.update_all(status: "paid", amount_charged_back_cents: 5_000)

    get participants_path

    assert_response :success
    assert_match "Alice Smith", response.body
    assert_no_match "Bob Jones", response.body
  end

  test "participants index excludes participants whose payment was fully refunded" do
    participants(:two).payments.update_all(status: "paid", amount_refunded_cents: 5_000)

    get participants_path

    assert_response :success
    assert_match "Alice Smith", response.body
    assert_no_match "Bob Jones", response.body
  end

  test "public list includes provisional tickets and removes them when the ticket is removed" do
    order = orders(:three)
    order.update_column(:status, "draft")
    participant = participants(:three)
    get participants_path
    assert_match "Carol Smith", response.body
    initial_count = css_select("tbody tr").size
    assert_select "p", text: /#{initial_count} results/

    order.remove_basket_product!(participant.draft_ticket.product.id)
    get participants_path
    assert_no_match "Carol Smith", response.body
    assert_select "p", text: /#{initial_count - 1} results/

    order.add_participant_ticket!(participant.reload)
    get participants_path
    assert_match "Carol Smith", response.body
    assert_select "p", text: /#{initial_count} results/
  end

  test "mine requires authentication" do
    get mine_participants_path

    assert_redirected_to new_user_session_path
  end

  test "mine shows only the signed in user's participants" do
    sign_in users(:one)

    get mine_participants_path

    assert_response :success
    assert_match "Alice Smith", response.body
    assert_match "Carol Smith", response.body
    assert_match "Victor Visitor", response.body
    assert_no_match "Dave Pending", response.body
    assert_no_match "Bob Jones", response.body
    assert_select "a.register-another-participant[aria-label='Register another participant'][href='#{new_participant_path}'] span.register-another-plus[aria-hidden='true']", text: "+"
    assert_select "tr.participant-row", count: 3
    assert_select "tr.participant-row[data-action='click->clickable-row#navigate'][data-clickable-row-url-value='#{participant_path(participants(:one))}'] a[href='#{participant_path(participants(:one))}']", text: "Alice Smith"
    assert_select "tr.participant-row[data-action='click->clickable-row#navigate'][data-clickable-row-url-value='#{participant_path(participants(:three))}'] a[href='#{participant_path(participants(:three))}']", text: "Carol Smith"
    assert_select "tr.participant-row[data-action='click->clickable-row#navigate'][data-clickable-row-url-value='#{participant_path(participants(:visitor_one))}'] a[href='#{participant_path(participants(:visitor_one))}']", text: "Victor Visitor"
    assert_select "a", text: "View", count: 0
  end

  test "participant pages display the effective status without editing controls" do
    participant = participants(:one)
    participant.update!(admin_status: "canceled")
    sign_in users(:one)
    get mine_participants_path
    assert_select "tr.participant-row", text: /Alice Smith.*Canceled/m
    get participant_path(participant)
    assert_select "dt", text: "Status" do
      assert_select "+ dd", text: "Canceled"
    end
    assert_select "select[name='participant[admin_status]']", count: 0
  end

  test "mine shows a canceled paid ticket as a canceled registration with a paid payment" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    ticket = participant.draft_ticket
    order = ticket.order
    pay_adjustment_order(order)

    workflow = ProductAdjustmentWorkflow.new(product: ticket.product, admin: users(:admin))
    preview = workflow.preview(type: "cancellation", effective_date: Date.new(2027, 3, 15))
    workflow.apply!(workflow.confirmation_for(preview))

    participant.reload
    assert_equal order, participant.latest_canceled_ticket_order
    assert_nil participant.current_ticket
    assert_not participant.valid_admission?
    assert participant.can_purchase_ticket?

    sign_in participant.user
    get mine_participants_path

    assert_response :success
    assert_select "tr[data-clickable-row-url-value=?]", participant_path(participant) do
      assert_select "td:nth-child(4) span", text: "Canceled"
      assert_select "td:nth-child(5) span", text: "Paid"
    end
  end

  test "mine redirects to show page when user has only one participant" do
    sign_in users(:two)

    get mine_participants_path

    assert_redirected_to participant_path(participants(:two))
    follow_redirect!
    assert_select "a[href=?]", new_participant_path, text: "Add another participant"
  end

  test "user menu shows singular registration link for one participant" do
    sign_in users(:two)

    get root_path

    assert_response :success
    assert_select "a[href='#{participant_path(participants(:two))}']", text: "My registration"
  end

  test "user menu shows plural registrations link for multiple participants" do
    sign_in users(:one)

    get root_path

    assert_response :success
    assert_select "a[href='#{mine_participants_path}']", text: "My registrations"
  end

  test "participants index shows presence period column" do
    get participants_path

    assert_response :success
    assert_select "th", text: "Presence"
    body = response.body
    assert_match "✅", body
    assert_match "❌", body
    assert_select "span[aria-label*='Week 1:']"
    assert_select "span[aria-label*='Weekend:']"
    assert_select "span[aria-label*='Week 2:']"
    assert_select "span[aria-label='Week 1: attending']"
    assert_select "span[aria-label='Week 1: not attending']"
  end

  test "show looks up the participant by uuid" do
    participant = participants(:one)
    sign_in participant.user

    get participant_path(participant)

    assert_response :success
    assert_equal participant.uuid, participant.to_param
    assert_match "Alice", response.body
    assert_match participant.email, response.body
    assert_match "Gender", response.body
    assert_match "Age group", response.body
    assert_select "a[href='#{edit_participant_path(participant)}']", text: "Edit"
    assert_select "a[href='#{mine_participants_path}'].btn-primary[aria-label='Back to participants'] span.participant-back-full", text: "Back to participants"
    assert_select "a[href='#{mine_participants_path}'].btn-primary span.participant-back-mobile", text: "Back"
  end

  test "show handles a legacy participant with no gender" do
    participant = participants(:one)
    participant.update_column(:gender, nil)
    sign_in participant.user

    get participant_path(participant)

    assert_response :success
    assert_select "dt", text: "Gender" do |labels|
      assert_equal "—", labels.first.next_element.text.strip
    end
    assert_select "a[href='#{edit_participant_path(participant)}']", text: "Edit"
  end

  test "show omits back to participants button for a user with one participant" do
    participant = participants(:two)
    sign_in participant.user

    get participant_path(participant)

    assert_response :success
    assert_select "a[href='#{mine_participants_path}']", count: 0
  end

  test "show does not expose personal details to another signed in user" do
    sign_in users(:two)

    get participant_path(participants(:one))

    assert_response :not_found
    assert_no_match "Alice Smith", response.body
  end

  test "edit requires authentication and participant ownership" do
    get edit_participant_path(participants(:one))
    assert_redirected_to new_user_session_path

    sign_in users(:two)
    get edit_participant_path(participants(:one))
    assert_response :not_found
  end

  test "owner can edit only gender country and club" do
    participant = participants(:one)
    sign_in participant.user

    get edit_participant_path(participant)

    assert_response :success
    assert_select "p", text: "Alice Smith"
    assert_select "select[name='participant[gender]']"
    assert_select "input[name='participant[country]'][type='hidden']"
    assert_select "input[name='participant[club]']"
    assert_select "input[name='participant[image_use_consent]'][type='radio']", count: 2
    assert_select "input[name^='user[']", count: 0
    assert_select "input[type='password']", count: 0
    assert_select "select[name='participant[age_group]']", count: 0
    assert_select "select[name='participant[attendance_option]']", count: 0
    assert_select "select[name='participant[participant_type]']", count: 0
    assert_select "input[name='participant[first_name]']", count: 0
    assert_select "input[name='participant[rank]']", count: 0

    patch participant_path(participant), params: {
      user: { full_name: "Tampered Name", email: "tampered@example.com", password: "newpassword123" },
      participant: { country: "DE", gender: "female", age_group: "50+", attendance_option: "weekend_only", participant_type: "visitor", club: "Berlin", first_name: "Tampered", image_use_consent: "false" }
    }

    assert_redirected_to participant_path(participant)
    assert_nil participant.user.reload.full_name
    assert_equal "test@example.com", participant.user.email
    assert_not participant.user.valid_password?("newpassword123")
    assert_equal "DE", participant.reload.country
    assert_equal "18-49", participant.age_group
    assert_equal "all_events", participant.attendance_option
    assert_equal "player", participant.participant_type
    assert_equal "Alice", participant.first_name
    assert_equal "female", participant.gender
    assert_equal "Berlin", participant.club
    assert_not participant.image_use_consent?
  end

  test "owner can edit visitor age group and attendance but not participant type" do
    participant = participants(:one)
    participant.update!(participant_type: "visitor")
    sign_in participant.user

    get edit_participant_path(participant)

    assert_response :success
    assert_select "select[name='participant[age_group]'] option[value='18-49'][selected]"
    assert_select "select[name='participant[attendance_option]'] option[value='all_events'][selected]"
    assert_select "select[name='participant[participant_type]']", count: 0

    patch participant_path(participant), params: { participant: {
      age_group: "50+", attendance_option: "weekend_only", participant_type: "player"
    } }

    assert_redirected_to participant_path(participant)
    participant.reload
    assert_equal "50+", participant.age_group
    assert_equal "weekend_only", participant.attendance_option
    assert_equal "visitor", participant.participant_type
  end

  test "visitor edit rejects invalid age group and attendance" do
    participant = participants(:one)
    participant.update!(participant_type: "visitor")
    sign_in participant.user

    patch participant_path(participant), params: { participant: { age_group: "invalid", attendance_option: "invalid" } }

    assert_response :unprocessable_entity
    assert_select "select[name='participant[age_group]']"
    assert_select "select[name='participant[attendance_option]']"
    assert_equal "18-49", participant.reload.age_group
    assert_equal "all_events", participant.attendance_option
  end

  test "show does not resolve a participant by sequential id" do
    participant = participants(:one)

    get "/participants/#{participant.id}"

    assert_response :not_found
  end

  test "show hides payment button and shows paid message for a paid participant" do
    participant = participants(:two)
    assert participant.paid?, "fixture participant should be paid"

    get participant_path(participant)

    assert_response :success
    assert_no_match "Proceed to Payment", response.body
    assert_match "Your registration is confirmed and paid.", response.body
    assert_match "No further action is required.", response.body
  end

  test "show shows payment button for a confirmed but unpaid participant" do
    participant = participants(:one)
    assert_not participant.paid?, "fixture participant should not be paid"

    get participant_path(participant)

    assert_response :success
    assert_match "Proceed to Payment", response.body
    assert_no_match "Your registration is confirmed and paid.", response.body
  end

  test "show uses normalized attendance labels" do
    participant = participants(:two)
    sign_in participant.user

    get participant_path(participant)

    assert_response :success
    assert_match "Weekend Only", response.body
    assert_no_match "Weekend only", response.body
  end

  test "participants index supports country filter and shows filtered results with flags" do
    orders(:three).update_column(:status, "draft")
    get participants_path, params: { country: "NL" }

    assert_response :success
    assert_select "tbody tr", count: 2
    assert_select "p", text: /2 results/
    assert_select "select[name='country'] option[value='NL'][selected='selected']"
    assert_select "td[data-country-code='NL'] img", count: 2
    assert_select "td[data-country-code='DE'] img", count: 0
  end

  test "participants index sorts by rank using rank integer values" do
    orders(:three).update_column(:status, "draft")
    get participants_path, params: { sort: "rank", direction: "desc" }

    assert_response :success

    body = response.body
    assert_operator body.index("Bob Jones"), :<, body.index("Alice Smith")
    assert_operator body.index("Alice Smith"), :<, body.index("Carol Smith")
    assert_match "Rank ↓", body
  end

  test "participants index defaults to rank descending then rating descending" do
    orders(:three).update_column(:status, "draft")
    get participants_path

    assert_response :success

    body = response.body
    # Bob and Erin share the same rank, so the higher rating (Bob 2100 > Erin 1500) comes first
    assert_operator body.index("Bob Jones"), :<, body.index("Erin Brown")
    assert_operator body.index("Erin Brown"), :<, body.index("Alice Smith")
    assert_operator body.index("Alice Smith"), :<, body.index("Carol Smith")
    assert_match "Rank ↓", body
  end

  test "participants index keeps participants without a rating last regardless of direction" do
    orders(:three).update_column(:status, "draft")
    get participants_path, params: { sort: "rating", direction: "desc" }

    assert_response :success
    body = response.body
    # Carol has no rating and must sort last even when descending
    assert_operator body.index("Bob Jones"), :<, body.index("Alice Smith")
    assert_operator body.index("Alice Smith"), :<, body.index("Carol Smith")

    get participants_path, params: { sort: "rating", direction: "asc" }

    assert_response :success
    body = response.body
    # Carol still sorts last when ascending
    assert_operator body.index("Alice Smith"), :<, body.index("Bob Jones")
    assert_operator body.index("Bob Jones"), :<, body.index("Carol Smith")
  end

  test "participants index renders an empty cell for a missing rating" do
    orders(:three).update_column(:status, "draft")
    get participants_path

    assert_response :success
    # The rating cell (5th column) for a participant without a rating should be blank
    assert_select "td:nth-child(5)", text: /\A\s*\z/, count: 1
  end

  test "participants index links ratings to EGD when a pin is present" do
    get participants_path

    assert_response :success
    assert_select "a[href='https://europeangodatabase.eu/EGD/Player_Card.php?&key=10000001'][class~='underline']", text: "1789"
    assert_select "a[href*='Player_Card.php?&key=']", count: 1
  end

  test "registration form is publicly accessible" do
    get new_participant_path

    assert_response :success
    assert_select "input[name='participant[egd_pin]']:not([type='hidden']):not([disabled])"
    assert_select "input[name='participant[accepted_terms_and_conditions]']", count: 0
    assert_select "input[name='participant[accepted_privacy_policy]']", count: 0
    assert_select "input[name='participant[image_use_consent]'][type='radio']", count: 2
    assert_select "input[name='participant[image_use_consent]'][type='radio'][checked]", count: 0
    assert_select "label[for='participant_attendance_option']", text: "Attendance period"
    assert_select "a[href='#{new_participant_path}'] span.header-register-now", text: "now"
  end

  test "registration form marks mandatory fields with an asterisk" do
    get new_participant_path

    assert_response :success
    assert_select "label[for='participant_first_name']", text: "First name *"
    assert_select "label[for='participant_last_name']", text: "Last name *"
    assert_select "label[for='participant_gender']", text: "Gender *"
    assert_select "label[for='participant_age_group']", text: "Age group *"
    assert_select "label[for='participant_country_display']", text: "Country *"
    assert_select "label[for='participant_email']", text: "Email *"
    assert_select "label[for='participant_participant_type']", text: "Participant type *"
  end

  test "registration form prefills and locks the email for signed in users" do
    sign_in users(:one)

    get new_participant_path

    assert_response :success
    assert_select "input#participant_email[readonly][value=?]", users(:one).email
    assert_select "p.text-gray-500", text: "Log out to use a different email for this registration."
    assert_select "p.text-gray-500", text: /multiple participants/, count: 0
  end

  test "registration form leaves the email editable for guests" do
    get new_participant_path

    assert_response :success
    assert_select "input#participant_email:not([readonly])"
    assert_select "div.md\\:col-span-2 p.text-gray-500", text: /multiple participants/
    assert_select "div.md\\:col-span-2 [data-egd-autocomplete-target='existingAccountNotice']"
  end

  test "registration displays an error for a missing email suffix" do
    assert_no_difference ["User.count", "Participant.count"] do
      params = duplicate_pin_participant_params(email: "john@example", egd_pin: nil)
      params[:participant][:gender] = ""
      params[:participant][:age_group] = ""
      post participants_path, params: params
    end

    assert_response :unprocessable_entity
    assert_select "li", text: "Email is invalid", count: 1
    assert_select "li", text: "Gender must be selected"
    assert_select "li", text: "Age group must be selected"
    assert_select "li", text: /User/, count: 0
  end

  test "create forces the signed in user's email even if a different one is submitted" do
    sign_in users(:one)

    assert_difference "Participant.count", 1 do
      post participants_path, params: {
        participant: {
          first_name: "Eve",
          last_name: "Adams",
          gender: "female",
          age_group: "18-49",
          country: "NL",
          participant_type: "visitor",
          image_use_consent: false,
          email: "someone-else@example.org"
        }
      }
    end

    assert_equal users(:one).email, Participant.order(:created_at).last.email
  end

  test "signed in user registration is confirmed immediately without an email and goes to the shopping basket" do
    sign_in users(:one)

    assert_no_emails do
      assert_difference "Participant.count", 1 do
        post participants_path, params: {
          participant: {
            first_name: "Extra",
            last_name: "Player",
            gender: "female",
            age_group: "18-49",
            country: "NL",
            club: "Amsterdam",
            rank: 27,
            participant_type: "player",
            attendance_option: "weekend_only",
            image_use_consent: false,
            email: users(:one).email
          }
        }
      end
    end

    participant = Participant.order(:created_at).last
    assert_equal users(:one), participant.user
    assert participant.confirmed?, "signed-in registration should be confirmed immediately"
    assert_redirected_to order_path
  end

  test "signed in visitor registration is confirmed immediately and goes to the participant page" do
    sign_in users(:one)

    assert_no_emails do
      post participants_path, params: {
        participant: {
          first_name: "Extra",
          last_name: "Visitor",
          gender: "female",
          age_group: "18-49",
          country: "NL",
          participant_type: "visitor",
          attendance_option: "weekend_only",
          image_use_consent: false,
          email: users(:one).email
        }
      }
    end

    participant = Participant.order(:created_at).last
    assert participant.confirmed?
    assert_redirected_to participant_path(participant)
    assert_nil participant.participant_ticket
    assert_nil participant.product
    assert_nil participant.order
    assert_equal "weekend_only", participant.reload.attendance_option
    assert_equal [false, true, false], [participant.first_week, participant.weekend, participant.second_week]
  end

  test "registration agreement references only the Terms and Conditions" do
    get new_participant_path

    assert_response :success
    assert_select "p.text-gray-800 a[href=?]", page_path("terms-and-conditions"), text: "Terms and Conditions"
    assert_select "p.text-gray-800 a[href=?]", page_path("privacy"), count: 0
    assert_no_match "Privacy Policy", css_select("p.text-gray-800").map(&:text).join(" ")
  end

  test "mobile navigation toggle uses a hamburger icon and no Navigation label" do
    get participants_path

    assert_response :success
    assert_select "button[data-responsive-menu-target='toggle'][aria-controls='site-menu-panel']" do
      assert_select "svg", count: 1
      assert_select "span", text: "Menu"
    end
    assert_select "button[data-responsive-menu-target='toggle']", text: /Navigation/, count: 0
  end

  test "registration form includes turnstile widget when site key is configured" do
    previous = ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"]
    ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"] = "1x00000000000000000000AA"
    get new_participant_path
    assert_select "div.cf-turnstile"
  ensure
    if previous.nil?
      ENV.delete("CLOUDFLARE_TURNSTILE_SITE_KEY")
    else
      ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"] = previous
    end
  end

  test "rejects registration when turnstile verification fails" do
    previous_secret = ENV["CLOUDFLARE_TURNSTILE_SECRET_KEY"]
    previous_site = ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"]
    ENV["CLOUDFLARE_TURNSTILE_SECRET_KEY"] = "test-secret-key"
    ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"] = "1x00000000000000000000AA"
    assert_no_difference("Participant.count") do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "jane@example.org",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          gender: "female",
          image_use_consent: true
        }
        # deliberately omitting cf-turnstile-response so token is blank → verify returns false
      }
    end
    assert_response :unprocessable_entity
  ensure
    if previous_secret.nil?
      ENV.delete("CLOUDFLARE_TURNSTILE_SECRET_KEY")
    else
      ENV["CLOUDFLARE_TURNSTILE_SECRET_KEY"] = previous_secret
    end
    if previous_site.nil?
      ENV.delete("CLOUDFLARE_TURNSTILE_SITE_KEY")
    else
      ENV["CLOUDFLARE_TURNSTILE_SITE_KEY"] = previous_site
    end
  end

  test "create without email fails and reports the missing email" do
    assert_no_difference("Participant.count") do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          gender: "female",
          image_use_consent: true
        }
      }
    end

    assert_response :unprocessable_entity
    assert_match "can&#39;t be blank", response.body
    assert_no_match(/User\s+(must exist|can&#39;t be blank)/i, response.body)
  end

  test "creates participant without authentication" do
    assert_difference("Participant.count", 1) do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "jane@example.org",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          club: "Utrecht",
          rank: 27,
          gender: "female",
          phone: "+31612345678",
          rating: 1742,
          image_use_consent: true,
          attendance_option: "weekend_only",
          egd_pin: "12345678"
        }
      }
    end

    participant = Participant.order(:id).last
    assert_redirected_to participant_path(participant)
    follow_redirect!
    assert_match "Registration Received", response.body
    assert_match "Registration received", response.body
    assert_match "Didn’t receive your email?", response.body
    assert_select "form[action='#{resend_registration_confirmation_path(participant)}'][method='post']"
    assert_select "input[type='email']", false,
      "resend form must not ask for or expose any email address"
    assert_select "input[name='user[email]']", false,
      "resend form must not expose the participant email address"
    assert_select "input[type='submit'][value='Resend confirmation email']"

    assert_equal "jane@example.org", participant.email
    assert_equal "player", participant.participant_type
    assert_equal false, participant.first_week
    assert_equal true, participant.weekend
    assert_equal false, participant.second_week
    assert_not participant.confirmed?
  end

  test "rejects a participant with a duplicate EGD pin" do
    assert_no_difference("Participant.count") do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "duplicate-pin@example.org",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          club: "Utrecht",
          rank: 27,
          gender: "female",
          image_use_consent: true,
          egd_pin: participants(:one).egd_pin
        }
      }
    end

    assert_response :unprocessable_entity
  end

  test "renders duplicate EGD pin errors when the unique index rejects a concurrent insert" do
    duplicate_pin = participants(:one).egd_pin
    duplicate_email = "concurrent-duplicate-pin@example.org"
    participant = participant_for_concurrent_insert(email: duplicate_email, egd_pin: duplicate_pin)
    error = duplicate_key_error_for("index_participants_on_egd_pin", with_result: true)
    participant.define_singleton_method(:save!) do |*|
      raise error
    end

    with_stubbed_participant_new(participant) do
      assert_no_difference("Participant.count") do
        post participants_path, params: duplicate_pin_participant_params(email: duplicate_email, egd_pin: duplicate_pin)
      end
    end

    assert_response :unprocessable_entity
    assert_match "already registered", response.body
  end

  test "re-raises unrelated unique index violations during concurrent participant registration" do
    duplicate_pin = participants(:one).egd_pin
    duplicate_email = "concurrent-other-constraint@example.org"
    participant = participant_for_concurrent_insert(email: duplicate_email, egd_pin: duplicate_pin)
    duplicate_error = duplicate_key_error_for("index_users_on_email", with_result: true)
    participant.define_singleton_method(:save!) do |*|
      raise duplicate_error
    end

    error = assert_raises(ActiveRecord::RecordNotUnique) do
      with_stubbed_participant_new(participant) do
        post participants_path, params: duplicate_pin_participant_params(email: duplicate_email, egd_pin: duplicate_pin)
      end
    end

    assert_includes error.message, "index_users_on_email"
  end

  test "does not subscribe to the newsletter at registration time" do
    assert_no_difference("NewsletterSubscription.count") do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "newsletter_signup@example.org",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          gender: "female",
          image_use_consent: false
        }
      }
    end

    assert_nil NewsletterSubscription.find_by(email: "newsletter_signup@example.org")
  end

  test "creates a user account when registering a new participant" do
    assert_difference("User.count", 1) do
      assert_emails 1 do
        post participants_path, params: {
          participant: {
            first_name: "Jane",
            last_name: "Doe",
            email: "new_user@example.org",
            participant_type: "player",
            age_group: "18-49",
            country: "NL",
            club: "Utrecht",
            gender: "female",
            image_use_consent: false
          }
        }
      end
    end

    user = User.find_by(email: "new_user@example.org")
    assert_not_nil user
    assert_equal "Jane Doe", user.full_name
  end

  test "sends the participant confirmation email when registering a new participant" do
    post participants_path, params: {
      participant: {
        first_name: "Jane",
        last_name: "Doe",
        email: "tailored@example.org",
        participant_type: "player",
        age_group: "18-49",
        country: "NL",
        club: "Utrecht",
        gender: "female",
        image_use_consent: false
      }
    }

    participant = Participant.order(:id).last
    email = ActionMailer::Base.deliveries.last
    assert_not_nil email
    assert_equal ["tailored@example.org"], email.to
    assert_equal "EGC 2027 – Please confirm your registration", email.subject
    body = email.body.decoded
    assert_match "Jane Doe", body
    assert_match "Utrecht", body
    confirmation_url = user_confirmation_url(confirmation_token: participant.user.confirmation_token, host: "example.com", protocol: "https")
    assert_match confirmation_url, body
  end

  test "redirects after participant registration when confirmation email delivery fails" do
    with_failing_confirmation_delivery do
      post participants_path, params: {
        participant: {
          first_name: "Jane",
          last_name: "Doe",
          email: "delivery_failure@example.org",
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          gender: "female",
          image_use_consent: false
        }
      }
    end

    participant = Participant.find_by!(email: "delivery_failure@example.org")
    assert_redirected_to participant_path(participant)
    assert_equal "Registration received, but we couldn't send a confirmation email. Please use the resend form on your registration page.", flash[:notice]
  end

  test "links participant to newly created user" do
    post participants_path, params: {
      participant: {
        first_name: "Jane",
        last_name: "Doe",
        email: "linked_user@example.org",
        participant_type: "player",
        age_group: "18-49",
        country: "NL",
        club: "Utrecht",
        gender: "female",
        image_use_consent: true
      }
    }

    participant = Participant.order(:id).last
    user = User.find_by(email: "linked_user@example.org")
    assert_not_nil participant.user
    assert_equal user, participant.user
  end

  test "links participant to existing user when the owner is signed in" do
    existing_user = users(:one)
    sign_in existing_user

    assert_difference("User.count", 0) do
      post participants_path, params: {
        participant: {
          first_name: "Test",
          last_name: "User",
          email: existing_user.email,
          participant_type: "player",
          age_group: "18-49",
          country: "NL",
          club: "Utrecht",
          gender: "female",
          image_use_consent: false
        }
      }
    end

    participant = Participant.order(:id).last
    assert_equal existing_user, participant.user
  end

  test "refuses a guest registration with an existing confirmed account email" do
    existing_user = users(:one)
    assert existing_user.confirmed?, "fixture user should be confirmed"

    assert_no_difference("Participant.count") do
      assert_emails 0 do
        post participants_path, params: {
          participant: {
            first_name: "Auto",
            last_name: "Confirmed",
            email: existing_user.email,
            participant_type: "player",
            age_group: "18-49",
            country: "NL",
            club: "Utrecht",
            gender: "male",
            image_use_consent: true
          }
        }
      end
    end

    assert_redirected_to new_user_session_path
    assert_match "log in first", flash[:alert]
  end

  test "does not confirm participant when user is unconfirmed" do
    post participants_path, params: {
      participant: {
        first_name: "Unconfirmed",
        last_name: "Person",
        email: "unconfirmed_new@example.org",
        participant_type: "player",
        age_group: "18-49",
        country: "DE",
        club: "Berlin",
        gender: "female",
        image_use_consent: false
      }
    }

    participant = Participant.order(:id).last
    assert_not participant.confirmed?
  end

  test "refuses a guest registration with an existing unconfirmed account email" do
    unconfirmed_user = User.create!(
      email: "pending_account@example.org",
      password: "password1234!",
      role: "regular"
    )
    assert_not unconfirmed_user.confirmed?, "user should be unconfirmed"

    assert_no_difference("Participant.count") do
      assert_emails 0 do
        post participants_path, params: {
          participant: {
            first_name: "Pending",
            last_name: "Account",
            email: unconfirmed_user.email,
            participant_type: "player",
            age_group: "18-49",
            country: "NL",
            club: "Utrecht",
            gender: "male",
            image_use_consent: false
          }
        }
      end
    end

    assert_redirected_to new_user_confirmation_path
    assert_match "confirm your email address", flash[:alert]
    assert_match "confirmation email was sent", flash[:alert]
    assert_match "check your spam folder", flash[:alert]
  end

  test "returns json from egd search" do
    # One-letter query returns [] without touching external network.
    get egd_search_participants_path, params: { q: "a" }

    assert_response :success
    assert_equal "application/json; charset=utf-8", response.content_type

    payload = JSON.parse(response.body)
    assert_equal [], payload
  end

  test "egd_registered reports a registered EGD pin with an alter url" do
    get egd_registered_participants_path, params: { egd_pin: participants(:one).egd_pin }

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal true, payload["registered"]
    assert_equal alter_registration_participants_path(egd_pin: participants(:one).egd_pin), payload["alter_url"]
  end

  test "egd_registered reports an unregistered EGD pin" do
    get egd_registered_participants_path, params: { egd_pin: "99999999" }

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal false, payload["registered"]
    assert_nil payload["alter_url"]
  end

  test "egd_registered treats a blank pin as unregistered" do
    get egd_registered_participants_path, params: { egd_pin: "" }

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal false, payload["registered"]
  end

  test "email_registered reports an existing confirmed account email with a sign in url" do
    post email_registered_participants_path, params: { email: users(:one).email }, as: :json

    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    payload = JSON.parse(response.body)
    assert_equal true, payload["registered"]
    assert_match "log in first", payload["message"]
    assert_equal new_user_session_path, payload["action_url"]
    assert_equal "Log in first", payload["action_label"]
  end

  test "email_registered does not require turnstile verification" do
    with_turnstile_configured do
      post email_registered_participants_path, params: { email: users(:one).email }, as: :json
    end

    assert_response :success
  end

  test "email_registered reports an existing unconfirmed account email with a confirmation url" do
    unconfirmed_user = User.create!(
      email: "pending_lookup@example.org",
      password: "password1234!",
      role: "regular"
    )
    assert_not unconfirmed_user.confirmed?, "user should be unconfirmed"

    post email_registered_participants_path, params: { email: unconfirmed_user.email }, as: :json

    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    payload = JSON.parse(response.body)
    assert_equal true, payload["registered"]
    assert_match "confirm your email address", payload["message"]
    assert_match "confirmation email was sent", payload["message"]
    assert_match "check your spam folder", payload["message"]
    assert_equal new_user_confirmation_path, payload["action_url"]
    assert_equal "Resend confirmation instructions", payload["action_label"]
  end

  test "email_registered treats a blank or unknown email as available" do
    post email_registered_participants_path, params: { email: "" }, as: :json

    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    payload = JSON.parse(response.body)
    assert_equal false, payload["registered"]
    assert_nil payload["action_url"]

    post email_registered_participants_path, params: { email: "available@example.org" }, as: :json

    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    payload = JSON.parse(response.body)
    assert_equal false, payload["registered"]
    assert_nil payload["action_url"]
  end

  test "alter_registration sends confirmed users to sign in with a flash" do
    assert users(:one).confirmed?, "fixture user should be confirmed"

    get alter_registration_participants_path, params: { egd_pin: participants(:one).egd_pin }

    assert_redirected_to new_user_session_path
    assert_equal "Login to alter your registration", flash[:notice]
  end

  test "alter_registration redirects unconfirmed users to the confirmation resend page" do
    participants(:unconfirmed).user.update_column(:confirmed_at, nil)

    get alter_registration_participants_path, params: { egd_pin: participants(:unconfirmed).egd_pin }

    assert_redirected_to new_user_confirmation_path
    assert_equal "Please confirm your email address to continue.", flash[:notice]
  end

  test "alter_registration redirects to new registration for an unknown pin" do
    get alter_registration_participants_path, params: { egd_pin: "99999999" }

    assert_redirected_to new_participant_path
  end

  test "resend_confirmation resends the confirmation email for an unconfirmed account" do
    participants(:unconfirmed).user.update_column(:confirmed_at, nil)

    assert_emails 1 do
      post resend_registration_confirmation_path(participants(:unconfirmed))
    end

    assert_redirected_to participant_path(participants(:unconfirmed))
    assert_equal "If your registration still needs confirming, we've sent a new confirmation email.", flash[:notice]
  end

  test "resend_confirmation redirects and preserves the previous token when delivery fails" do
    user = participants(:unconfirmed).user
    user.update_columns(confirmed_at: nil, confirmation_token: "previous-token")

    with_failing_confirmation_delivery do
      post resend_registration_confirmation_path(participants(:unconfirmed))
    end

    assert_redirected_to participant_path(participants(:unconfirmed))
    assert_equal "We couldn't send a confirmation email. Please try again later.", flash[:alert]
    assert_equal "previous-token", user.reload.confirmation_token
  end

  test "resend_confirmation does not send an email for a confirmed account" do
    assert users(:one).confirmed?, "fixture user should be confirmed"

    assert_emails 0 do
      post resend_registration_confirmation_path(participants(:one))
    end

    assert_redirected_to participant_path(participants(:one))
  end

  test "resend_confirmation never exposes the participant email address" do
    participants(:unconfirmed).user.update_column(:confirmed_at, nil)

    post resend_registration_confirmation_path(participants(:unconfirmed))
    follow_redirect!

    assert_no_match participants(:unconfirmed).email, response.body
  end

  private

  def with_failing_confirmation_delivery
    mailer = Devise.mailer
    original_confirmation_instructions = mailer.method(:confirmation_instructions)
    mailer.define_singleton_method(:confirmation_instructions) do |*|
      Object.new.tap { |message| message.define_singleton_method(:deliver_now) { raise "delivery failed" } }
    end
    yield
  ensure
    mailer.define_singleton_method(:confirmation_instructions, original_confirmation_instructions)
  end

  def duplicate_pin_participant_params(email:, egd_pin:)
    {
      participant: {
        first_name: "Jane",
        last_name: "Doe",
        email: email,
        participant_type: "player",
        age_group: "18-49",
        country: "NL",
        club: "Utrecht",
        rank: 27,
        gender: "female",
        image_use_consent: true,
        egd_pin: egd_pin
      }
    }
  end

  def participant_for_concurrent_insert(email:, egd_pin:)
    Participant.new(duplicate_pin_participant_params(email: email, egd_pin: egd_pin)[:participant])
  end

  def with_stubbed_participant_new(participant)
    original_new = Participant.method(:new)
    Participant.define_singleton_method(:new) { |*args, **kwargs, &block| participant }
    yield
  ensure
    Participant.define_singleton_method(:new) do |*args, **kwargs, &block|
      original_new.call(*args, **kwargs, &block)
    end
  end

  def duplicate_key_error_for(constraint_name, with_result: false)
    message = "PG::UniqueViolation: ERROR: duplicate key value violates unique constraint \"#{constraint_name}\""
    return ActiveRecord::RecordNotUnique.new(message) unless with_result

    result = Object.new
    result.define_singleton_method(:error_field) do |field|
      constraint_name if field == PG::Result::PG_DIAG_CONSTRAINT_NAME
    end

    cause = StandardError.new(message)
    cause.define_singleton_method(:result) { result }

    begin
      raise cause
    rescue StandardError
      raise ActiveRecord::RecordNotUnique, message
    end
  rescue ActiveRecord::RecordNotUnique => error
    error
  end
end
