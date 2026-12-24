require "test_helper"

class RegistrationNoticesTest < ActiveSupport::TestCase
  def notices(participant)
    RegistrationNotices.new([participant]).for(participant)
  end

test "notice summary counts categories and slice preserves group boundaries" do
  one = { own: [{ category: :missing_admission }], others: [], orders: [] }
  assert_equal "1 participant without ticket", RegistrationNotices.summary(one)
  same = { own: [], others: [], orders: [{ category: :unpaid }, { category: :unpaid }] }
  assert_equal "2 unpaid orders", RegistrationNotices.summary(same)
  mixed = { own: one[:own], others: [], orders: same[:orders] }
  assert_equal "3 issues", RegistrationNotices.summary(mixed)
  assert_equal({ own: [], others: [], orders: same[:orders].first(1) }, RegistrationNotices.slice(mixed, offset: 1, limit: 1))
end

test "paid participant with an unconfirmed user has a group information notice" do
  participant = participants(:four)
  participant.user.update_column(:confirmed_at, nil)
  result = notices(participant.reload)
  assert_equal "paid", participant.status
  assert result[:own].any? { |item| item[:category] == :user_unconfirmed && item[:kind] == :info }
  participant.user.update_column(:confirmed_at, Time.current)
  assert_not notices(participant.reload)[:own].any? { |item| item[:category] == :user_unconfirmed }

  unconfirmed = participants(:unconfirmed)
  unconfirmed.order.update_column(:status, "draft")
  assert_equal "unconfirmed", unconfirmed.reload.status
  assert_not notices(unconfirmed)[:own].any? { |item| item[:category] == :user_unconfirmed }
end

test "the user confirmation notice is visible to other group participants" do
  paid = participants(:four)
  other = participants(:visitor_one)
  other.update_columns(user_id: paid.user_id)
  paid.user.update_column(:confirmed_at, nil)
  assert notices(other.reload)[:others].any? { |item| item[:category] == :user_unconfirmed && item[:participant].id == paid.id }
  paid.update_column(:admin_status, "canceled")
  assert_not notices(other.reload)[:others].any? { |item| item[:category] == :user_unconfirmed && item[:participant].id == paid.id }
end

  test "canceled participants and admin cancellation are distinct" do
    participant = participants(:three)
    participant.participant_tickets.each { |ticket| ticket.update_columns(invalidated_at: Time.current) }
    assert_equal "canceled", participant.reload.status
    assert_not notices(participant)[:own].any? { |item| item[:kind] == :warning }
    participant.update_columns(admin_status: "canceled")
    own = notices(participant.reload)[:own]
    assert_not own.any? { |item| item[:kind] == :warning }
    assert own.any? { |item| item[:kind] == :info }
  end

  test "paid tickets remain valid after administrative cancellation" do
    participant = participants(:four)
    assert participant.valid_admission?
    participant.update_columns(admin_status: "canceled")
    assert participant.reload.valid_admission?
    assert notices(participant)[:own].any? { |item| item[:kind] == :info }
  end

  test "open checkout warns and pending payment is informational" do
    participant = participants(:one)
    payment = payments(:open_payment)
    payment.update_columns(status: "open", provider: "mollie")
    assert notices(participant)[:orders].any? { |item| item[:order].id == payment.order_id && item[:kind] == :warning }
    payment.update_columns(status: "pending")
    items = notices(participant)[:orders].select { |item| item[:order].id == payment.order_id }
    assert items.any? { |item| item[:text] == "Payment is still processing." }
    assert_not items.any? { |item| item[:kind] == :warning }
  end

  test "chargeback is informational and identifies its order" do
    participant = participants(:four)
    payment = payments(:manual_payment)
    payment.update_columns(amount_charged_back_cents: 1)
    assert notices(participant)[:orders].any? { |item| item[:order].id == payment.order_id && item[:text].include?("chargeback") && item[:kind] == :info }
  end
test "draft with products is informational while empty draft is ignored" do
  participant = participants(:three)
  order = orders(:three)
  order.update_columns(status: "draft")
  item = notices(participant)[:orders].find { |entry| entry[:order].id == order.id }
  assert_equal :info, item[:kind]
  assert_equal "Unfinished basket.", item[:text]
  Product.where(order: order).delete_all
  assert_not notices(participant)[:orders].any? { |entry| entry[:order].id == order.id }
end

test "provisional tickets do not produce a missing admission warning" do
  participant = participants(:three)
  participant.order.update_column(:status, "draft")
  assert_equal "email_confirmed", participant.reload.status
  assert_not notices(participant)[:own].any? { |item| item[:category] == :missing_admission }
end

test "visitor needs no admission and inherits other group member notices" do
  visitor = participants(:visitor_one)
  other = participants(:three)
  other.update_columns(user_id: visitor.user_id, admin_status: "canceled")
  result = notices(visitor.reload)
  assert_not result[:own].any? { |item| item[:text].include?("admission") }
  assert result[:others].any? { |item| item[:participant].id == other.id && item[:kind] == :info }
end

test "full refund removes valid admission and produces no unpaid order warning" do
  participant = participants(:four)
  payment = payments(:manual_payment)
  payment.update_columns(amount_refunded_cents: payment.order.display_total_cents)
  assert_not participant.reload.valid_admission?
  assert_equal "canceled", participant.status
  result = notices(participant)
  assert_not result[:own].any? { |item| item[:kind] == :warning }
  assert_not result[:orders].any? { |item| item[:order].id == payment.order_id && item[:kind] == :warning }
end

test "hostel booking is grouped under its unpaid order and not warned in a draft" do
  participant = participants(:one)
  booking = participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
  order = booking.order
  draft = notices(participant)[:orders].select { |item| item[:order].id == order.id }
  assert_equal [:info], draft.map { |item| item[:kind] }
  order.update_columns(status: "submitted")
  submitted = notices(participant)[:orders].select { |item| item[:order].id == order.id }
  assert_equal 1, submitted.size
  assert_equal :warning, submitted.first[:kind]
  assert_includes submitted.first[:bookings], booking
end
end
