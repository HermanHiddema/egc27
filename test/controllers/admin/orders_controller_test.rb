require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  test "draft order list uses preloaded payments for delete actions" do
    drafts = [users(:one), users(:two)].map { |user| user.orders.create!(status: "draft") }
    sign_in users(:admin)
    payment_queries = []
    callback = ->(_name, _start, _finish, _id, payload) do
      sql = payload[:sql].to_s
      payment_queries << sql if sql.match?(/SELECT .* FROM "payments".*"payments"\."order_id"\s*=/i)
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { get admin_orders_path }

    assert_response :success
    drafts.each { |draft| assert_select "form[action=?]", discard_admin_order_path(draft) }
    assert_empty payment_queries
  end

  test "admin selection and addition allow refunded tickets but exclude valid tickets" do
    participant = participants(:two)
    draft = users(:two).orders.create!(status: "draft")
    sign_in users(:admin)
    get participants_admin_order_path(draft), params: { q: participant.first_name }
    assert_empty response.parsed_body
    payments(:paid_payment).update!(amount_refunded_cents: participant.order.total_cents)
    participant.update!(admin_status: "canceled")
    get participants_admin_order_path(draft), params: { q: participant.first_name }
    assert_includes response.parsed_body.map { |item| item["id"] }, participant.id
    assert_difference "ParticipantTicket.count", 1 do
      post add_participant_admin_order_path(draft), params: { participant_id: participant.id }
    end
    assert_redirected_to edit_admin_order_path(draft)
  end

  test "participant search continues past a batch of valid tickets" do
    sign_in users(:admin)
    draft = users(:admin).orders.create!(status: "draft")
    template = participants(:two).attributes.except("id", "uuid", "egd_pin")
    rows = 37.times.map do |index|
      template.merge("first_name" => format("Batch%02d", index), "last_name" => "Search")
    end
    ids = Participant.insert_all!(rows, returning: %w[id]).rows.flatten
    now = Time.current
    ticket_ids = ParticipantTicket.insert_all!(ids.first(25).map { |id| { participant_id: id, created_at: now, updated_at: now } }, returning: %w[id]).rows.flatten
    Product.insert_all!(ticket_ids.map do |id|
      { order_id: orders(:two).id, productable_type: "ParticipantTicket", productable_id: id,
        price_cents: 5000, created_at: now, updated_at: now }
    end)

    get participants_admin_order_path(draft), params: { q: "Batch" }, as: :json

    assert_response :success
    assert_equal ids[25, 10], response.parsed_body.map { |entry| entry.fetch("id") }
  end

test "submitted order rows open their details and retain other links and actions" do
  sign_in users(:admin)
  order = orders(:three)
  filters = { sort: "total", direction: "desc", status: ["awaiting"] }
  get admin_orders_path(**filters)
  assert_response :success
  assert_select "tr[data-controller='clickable-row'][data-action='click->clickable-row#navigate'][data-clickable-row-url-value=?]", admin_order_path(order, **filters) do
    assert_select "a[href=?]", admin_user_path(order.user)
    assert_select "a[href=?]", new_admin_order_payment_path(order)
    assert_select "form[action=?] button", cancel_admin_order_path(order)
  end
end

  test "order products link to participant ticket and participant details" do
    sign_in users(:admin)
    ticket = participant_tickets(:three)
    participant = ticket.participant

    get admin_order_path(ticket.order)

    assert_response :success
    assert_select "a[href=?]", admin_participant_ticket_path(ticket), text: "Participant ticket ##{ticket.id}"
    assert_select "a[href=?]", admin_participant_path(participant), text: "#{participant.first_name} #{participant.last_name}"
    assert_select "p", text: "#{CongressPassPricing.new(attendance_option: participant.attendance_option).attendance_label} · age #{participant.age_group}"
    assert_select "a[href=?]", edit_admin_participant_path(participant), count: 0
    assert_match(/Participant ticket ##{ticket.id}<\/a>\s+for\s+<a/, response.body)
  end

  test "order products link to hostel booking details" do
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26), single_rooms: 1)
    sign_in users(:admin)

    get admin_order_path(booking.order)

    assert_response :success
    assert_select "a[href=?]", admin_hostel_booking_path(booking), text: "Hostel booking ##{booking.id}"
  end

  test "an admin can cancel an unpaid order while preserving history and recording the actor" do
    sign_in users(:admin)
    order = orders(:three)
    ticket = participant_tickets(:three)
    payment = order.payments.create!(status: "failed", amount_cents: order.total_cents, description: "Failed attempt")

    patch cancel_admin_order_path(order)

    assert_redirected_to admin_orders_path
    assert order.reload.cancelled?
    get admin_order_path(order)
assert_select "span.border-red-200.bg-red-50.text-red-800", text: "Order canceled"
assert_select "section", text: /Order history/ do
  assert_select "li", text: /Order canceled.*#{Regexp.escape(users(:admin).display_name)}/
end
    assert ticket.reload.invalidated_at
    assert_equal payment, order.payments.reload.sole
    assert_equal users(:admin).id.to_s, order.versions.reload.last.whodunnit
  end

test "order history reads historical timestamped changes" do
  sign_in users(:admin)
  order = orders(:three)
  timestamp = Time.zone.parse("2026-11-18 18:26:55")
  PaperTrail::Version.create!(item_type: "Order", item_id: order.id, event: "update",
    whodunnit: users(:admin).id.to_s, object_changes: YAML.dump({ "cancelled_at" => [nil, timestamp], "updated_at" => [timestamp - 1.minute, timestamp], "payment_date" => [nil, Date.new(2026, 11, 18)] }))

  get admin_order_path(order)
  assert_response :success
  assert_select "section", text: /Order history/ do
    assert_select "li", text: /Order canceled/
  end
end

  test "a non-admin cannot cancel an order" do
    sign_in users(:one)
    order = orders(:three)
    ticket = participant_tickets(:three)

    patch cancel_admin_order_path(order)

    assert_redirected_to root_path
    assert_not order.reload.cancelled?
    assert_nil ticket.reload.invalidated_at
  end

  test "invalid or stale return Orders are ignored and cancellation falls back to the overview" do
    sign_in users(:admin)
    deleted_draft = users(:admin).orders.create!(status: "draft")
    deleted_draft.destroy!

    [deleted_draft.id, orders(:one).id, "https://example.com"].each do |return_id|
      get admin_order_path(orders(:three)), params: { return_order_id: return_id }
      assert_response :success
      assert_select "input[name='return_order_id']", count: 0
      assert_select "a[href='#{admin_orders_path}']", text: "Orders"
    end

    patch cancel_admin_order_path(orders(:three)), params: { return_order_id: deleted_draft.id }

    assert_redirected_to admin_orders_path
    assert orders(:three).reload.cancelled?
  end

  test "failed cancellation keeps the draft return link on the unpaid Order" do
    sign_in users(:admin)
    draft = users(:admin).orders.create!(status: "draft")
    order = orders(:one)

    patch cancel_admin_order_path(order), params: { return_order_id: draft.id }

    assert_redirected_to admin_order_path(order, return_order_id: draft.id)
    assert_not order.reload.cancelled?
    follow_redirect!
    assert_select "[role='alert']", text: /Order could not be cancelled/
    assert_select "a[href='#{new_participant_admin_order_path(draft)}']", text: "Back to adding participants to Order ##{draft.id}"
  end

  test "deleting a linked unpaid draft returns to the original draft participant selection" do
    sign_in users(:admin)
    draft = users(:admin).orders.create!(status: "draft")
    unpaid_draft = users(:two).orders.create!(status: "draft")
    get admin_order_path(unpaid_draft), params: { return_order_id: draft.id }
    assert_select "form[action='#{discard_admin_order_path(unpaid_draft)}']" do
      assert_select "input[name='return_order_id'][value='#{draft.id}']"
    end

    assert_difference "Order.count", -1 do
      delete discard_admin_order_path(unpaid_draft), params: { return_order_id: draft.id }
    end

    assert_redirected_to new_participant_admin_order_path(draft)
    assert draft.reload.editable?
  end

  test "the order date column is labeled as a creation date" do
    sign_in users(:admin)

    get admin_orders_path

    assert_response :success
    assert_select "th", text: /Created/
  end

  test "status filter loads product details only for matching orders" do
    sign_in users(:admin)
    product_records_loaded = 0
    subscriber = ->(_name, _start, _finish, _id, payload) do
      product_records_loaded += payload[:record_count] if payload[:class_name] == "Product"
    end

    ActiveSupport::Notifications.subscribed(subscriber, "instantiation.active_record") do
      get admin_orders_path, params: { status: ["paid"] }
    end

    assert_response :success
    assert_select "a[href^=?]", admin_order_path(orders(:two)), text: "##{orders(:two).id}"
    assert_select "a[href^=?]", admin_order_path(orders(:three)), text: "##{orders(:three).id}", count: 0
    assert_equal 2, product_records_loaded
  end

  test "draft and submitted orders have distinct sections with filters in the submitted section" do
    sign_in users(:admin)
    users(:admin).orders.create!(status: "draft")

    get admin_orders_path

    assert_response :success
    assert_select "details:not([open])" do
      assert_select "summary.text-xl.font-semibold", text: "Orders still in draft"
      assert_select "a", text: /Order #/
    end
    assert_select "section[aria-labelledby='submitted-orders-heading']" do
      assert_select "h2#submitted-orders-heading", text: "Submitted Orders"
      assert_select "form[action='#{admin_orders_path}'] input[name='status[]']"
      assert_select "table"
    end
  end

  test "order details return to the selected overview sort and filters" do
    sign_in users(:admin)
    order = orders(:three)
    overview = { sort: "total", direction: "asc", status: %w[awaiting failed] }

    get admin_orders_path, params: overview

    assert_response :success
    assert_select "a[href=?]", admin_order_path(order, **overview), text: "##{order.id}"

    get admin_order_path(order), params: overview

    assert_response :success
    assert_select "a[href=?]", admin_orders_path(**overview), text: "Orders"

    get admin_orders_path, params: overview
    assert_select "input#status_awaiting[checked]"
    assert_select "input#status_failed[checked]"
    assert_select "th a", text: /Total.*↑/
  end

  test "order detail return links ignore invalid overview parameters" do
    sign_in users(:admin)

    get admin_order_path(orders(:three)), params: { sort: "invalid", direction: "invalid", status: %w[awaiting invalid], return_to: "https://example.com" }

    assert_response :success
    assert_select "a[href=?]", admin_orders_path(status: ["awaiting"]), text: "Orders"
  end

  test "manual payment action is shown for an unpaid order on the list and details" do
    sign_in users(:admin)
    order = orders(:three)

    get admin_orders_path
    assert_select "a[href='#{new_admin_order_payment_path(order)}']", text: "Add payment"
    assert_select "form[action='#{cancel_admin_order_path(order)}'] button", text: "Cancel order"

    get admin_order_path(order)
    assert_select "a[href='#{new_admin_order_payment_path(order)}']", text: "Add payment"
  end

  test "cancellation confirmations describe the products on both Order pages" do
    sign_in users(:admin)
    user = users(:one)
    2.times do |index|
      user.participants.create!(
        first_name: "Player#{index}", last_name: "Example", email: user.email, country: "NL", club: "Club",
        age_group: "18-49", gender: "female", attendance_option: "weekend_only", image_use_consent: true
      )
      user.hostel_bookings.create!(arrival_date: "2027-07-24", departure_date: "2027-07-25", single_rooms: 1)
    end
    mixed = user.orders.drafts.sole
    mixed.update_column(:status, "submitted")
    hostel_only = users(:admin).hostel_bookings.create!(arrival_date: "2027-07-24", departure_date: "2027-07-25", single_rooms: 1).order
    hostel_only.update_column(:status, "submitted")
    ticket_only = orders(:three)

    messages = {
      mixed => "Cancel Order #{mixed.id} containing 2 Participant tickets and 2 Hostel bookings? Participant registrations will be kept.",
      hostel_only => "Cancel Order #{hostel_only.id} containing 1 Hostel booking? Participant registrations will be kept.",
      ticket_only => "Cancel Order #{ticket_only.id} containing 1 Participant ticket? Participant registrations will be kept."
    }

    get admin_orders_path
    assert_response :success
    messages.each do |order, message|
      assert_select "form[action='#{cancel_admin_order_path(order)}'][data-controller='order-cancellation'][data-order-cancellation-message-value=?]", message
    end
    assert_select "dialog#order-cancellation-dialog" do
      assert_select "button", text: "OK"
      assert_select "button", text: "Do not cancel"
    end

    messages.each do |order, message|
      get admin_order_path(order)
      assert_response :success
      assert_select "form[action='#{cancel_admin_order_path(order)}'][data-controller='order-cancellation'][data-order-cancellation-message-value=?]", message
    end
  end

  test "manual payment action is hidden while a payment is open, pending or authorized" do
    sign_in users(:admin)
    order = orders(:three)
    payment = order.payments.create!(status: "open", amount_cents: order.total_cents, description: "Mollie")

    %w[open pending authorized].each do |status|
      payment.update!(status: status)
      get admin_orders_path
      assert_select "a[href='#{new_admin_order_payment_path(order)}']", count: 0
      get admin_order_path(order)
      assert_select "a[href='#{new_admin_order_payment_path(order)}']", count: 0
    end
  end
end
