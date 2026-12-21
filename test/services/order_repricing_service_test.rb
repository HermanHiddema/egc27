require "test_helper"

class OrderRepricingServiceTest < ActiveSupport::TestCase
  test "reprices an eligible participant order and is idempotent" do
    participant = participants(:three)
    order = participant.order
    order.update_column(:status, "draft")
    product = order.products.sole
    date = Date.new(2027, 2, 1)
    expected = participant.participant_ticket.price_for(date:)

    OrderRepricingService.call(order:, date:)
    updated_at = product.reload.updated_at
    OrderRepricingService.call(order:, date:)

    assert_equal expected, product.reload.price_cents
    assert_equal updated_at, product.updated_at
    assert_equal expected, order.reload.total_cents
  end

  test "does not reprice an order with a paid payment" do
    order = participants(:two).order
    product = order.products.sole
    old_price = product.price_cents

    OrderRepricingService.call(order:, date: Date.new(2027, 2, 1))

    assert_equal old_price, product.reload.price_cents
  end

  test "does not reprice an unpaid submitted order" do
    participant = participants(:three)
    order = participant.order
    product = order.products.sole
    old_price = product.price_cents
    date = Date.new(2027, 6, 1)
    assert_not_equal old_price, participant.participant_ticket.price_for(date: date)

    OrderRepricingService.call(order: order, date: date)

    assert_equal old_price, product.reload.price_cents
    assert_equal old_price, order.reload.total_cents
  end

  test "refunds and chargebacks leave the paid order closed and its price unchanged" do
    order = participants(:two).order
    product = order.products.sole
    payment = payments(:paid_payment)
    original_price = product.price_cents
    original_amount = payment.amount_cents

    [[:amount_refunded, "10.00"], [:amount_charged_back, "50.00"]].each do |field, amount|
      payment.sync_from_mollie!(OpenStruct.new(status: "paid", field => OpenStruct.new(value: amount)))
      OrderRepricingService.call(order:, date: Date.new(2027, 6, 1))

      assert order.closed?
      assert_equal "paid", payment.reload.status
      assert_equal original_price, product.reload.price_cents
      assert_equal original_amount, payment.amount_cents
    end
  end

  test "reprices hostel booking products and persists the current tier" do
    booking = users(:one).hostel_bookings.create!(
      arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 27),
      double_rooms: 1
    )
    product = booking.order.products.sole
    old_price = product.price_cents

    OrderRepricingService.call(order: booking.order, date: Date.new(2027, 6, 1))

    expected_price = 3 * 8_500
    assert_not_equal old_price, product.reload.price_cents
    assert_equal expected_price, product.price_cents
    assert_equal expected_price, booking.reload.amount_cents
    assert_equal 8_500, booking.price_lines.first.unit_price_cents
    assert_equal Date.new(2027, 6, 1), booking.priced_on
  end

  test "a pending Mollie attempt protects hostel booking prices" do
    booking = users(:one).hostel_bookings.create!(
      arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 27),
      double_rooms: 1
    )
    order = booking.order
    order.update_column(:status, "submitted")
    original_amount = booking.amount_cents
    payment = Payment.create!(order:, amount_cents: original_amount, description: "Pending hostel booking", status: "pending")

    OrderRepricingService.call(order:, date: Date.new(2027, 6, 1))

    assert_equal original_amount, booking.reload.amount_cents
    assert_equal original_amount, booking.product.reload.price_cents
    assert_equal original_amount, payment.reload.amount_cents
  end

  test "a failed hostel payment reprices the draft order for the next attempt" do
    booking = users(:one).hostel_bookings.create!(
      arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 27),
      double_rooms: 1
    )
    order = booking.order
    old_amount = booking.amount_cents
    payment = Payment.create!(order:, amount_cents: old_amount, description: "Hostel booking", status: "pending")

    travel_to Date.new(2027, 6, 1) do
      payment.update!(status: "failed")
    end

    assert_equal 3 * 8_500, booking.reload.amount_cents
    assert_equal booking.amount_cents, booking.product.reload.price_cents
    assert_equal old_amount, payment.reload.amount_cents
  end

  test "a pending Mollie attempt protects its original price through payment success" do
    participant = participants(:three)
    order = participant.order
    product = order.products.sole
    old_price = product.price_cents
    payment = Payment.create!(order:, amount_cents: old_price, description: "Pending attempt", status: "pending")

    OrderRepricingService.call(order:, date: Date.new(2027, 2, 1))
    payment.update!(status: "paid")
    OrderRepricingService.call(order:, date: Date.new(2027, 6, 1))

    assert_equal old_price, product.reload.price_cents
    assert_equal old_price, payment.reload.amount_cents
  end

  %w[failed expired canceled].each do |status|
    test "a #{status} Mollie attempt reprices a draft while preserving the attempt amount" do
      participant = participants(:three)
      order = participant.order
      order.update_column(:status, "draft")
      product = order.products.sole
      old_price = product.price_cents
      payment = Payment.create!(order:, amount_cents: old_price, description: "Pending attempt", status: "pending")
      current_price = participant.participant_ticket.price_for(date: Date.new(2027, 2, 1))

      travel_to Date.new(2027, 2, 1) do
        payment.update!(status: status)
      end

      assert_equal current_price, product.reload.price_cents
      assert_equal old_price, payment.reload.amount_cents
      assert_equal current_price, Payment.build_for(participant).amount_cents
    end
  end

  test "an unsuccessful Mollie attempt leaves historical submitted order prices unchanged" do
    booking = participant = nil
    travel_to Date.new(2027, 1, 1) do
      booking = users(:one).hostel_bookings.create!(
        arrival_date: Date.new(2027, 7, 24),
        departure_date: Date.new(2027, 7, 27),
        double_rooms: 1
      )
      participant = participants(:three).dup
      participant.uuid = SecureRandom.uuid
      participant.egd_pin = nil
      participant.save!
    end
    order = booking.order
    ticket_product = participant.participant_ticket.product
    original_ticket_price = ticket_product.price_cents
    original_booking_price = booking.amount_cents
    assert_not_equal participant.participant_ticket.price_for(date: Date.new(2027, 6, 1)), original_ticket_price
    assert_not_equal 3 * 8_500, original_booking_price
    order.update_column(:status, "submitted")
    payment = Payment.create!(order:, amount_cents: order.total_cents, description: "Historical attempt", status: "pending")
    original_payment_amount = payment.amount_cents

    travel_to Date.new(2027, 6, 1) { payment.update!(status: "failed") }
    OrderRepricingService.call(order: order, date: Date.new(2027, 6, 1))

    assert_equal "submitted", order.reload.status
    assert_equal original_ticket_price, ticket_product.reload.price_cents
    assert_equal original_booking_price, booking.reload.amount_cents
    assert_equal original_booking_price, booking.product.reload.price_cents
    assert_equal original_payment_amount, payment.reload.amount_cents
  end

  test "participant ticket and hostel booking products store their prices at creation" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.age_group = "12-17"
    participant.attendance_option = "weekend_only"
    participant.save!

    product = participant.order.products.find_by!(productable: participant.participant_ticket)
    assert_equal participant.participant_ticket.price_for, product.price_cents

    booking = users(:one).hostel_bookings.create!(
      arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 25),
      mixed_dorm_beds: 1
    )
    assert_equal booking.amount_cents, booking.product.price_cents
  end
end
