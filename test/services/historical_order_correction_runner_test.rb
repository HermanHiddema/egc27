require "test_helper"
require "stringio"

class HistoricalOrderCorrectionRunnerTest < ActiveSupport::TestCase
  setup do
    @participant = participants(:unconfirmed)
    @owner = @participant.user
    @order = @participant.order
  end

  test "dry run leaves historical records and baskets unchanged" do
    old_attributes = @order.attributes
    output = StringIO.new
    assert_no_difference ["Order.count", "Product.count", "ParticipantTicket.count", "HistoricalOrderCorrection.count"] do
      HistoricalOrderCorrectionRunner.new(output: output).call
    end
    assert_equal old_attributes, @order.reload.attributes
    assert_nil @owner.orders.drafts.first
    assert_match "Would correct User #{@owner.id}", output.string
    assert_match "User #{@owner.id}, Order #{@order.id},", output.string
  end

  test "apply requires maintenance lock and preserves original tickets" do
    assert_raises(RuntimeError) { HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call }
    OrderCorrectionLock.set!(true)
    old_ticket = @participant.participant_tickets.sole
    original_product = old_ticket.product
    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    assert_equal "canceled", @order.reload.status
    assert_nil old_ticket.reload.invalidated_at
    assert_equal @order, original_product.reload.order
    replacement = @participant.reload.draft_ticket
    assert_not_nil replacement
    assert_not_equal old_ticket.id, replacement.id
    assert_equal "unconfirmed", @participant.reload.status
    correction = HistoricalOrderCorrection.find_by!(order: @order)
    assert_equal replacement.product, correction.historical_order_correction_items.sole.replacement_product
    assert_not HistoricalOrderCorrectionNotice.find_by!(user: @owner).ticket_only?
    assert OrderCorrectionLock.enabled?
    assert_no_difference ["Order.count", "Product.count", "ParticipantTicket.count", "HistoricalOrderCorrection.count"] do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end
  end

  test "replacement ticket uses the participant's current attendance and price" do
    original = @participant.participant_tickets.sole
    original_price = original.product.price_cents
    @participant.update_columns(first_week: false, weekend: true, second_week: false)
    OrderCorrectionLock.set!(true)

    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call

    replacement = @participant.reload.draft_ticket
    assert_equal "weekend_only", replacement.participant.attendance_option
    assert_equal CongressPassPricing.new(attendance_option: "weekend_only", age_group: @participant.age_group, payment_date: Date.current).price_cents,
      replacement.product.price_cents
    assert_equal original_price, original.product.reload.price_cents
  end

  test "multiple unpaid orders restore one ticket and report other products for review" do
    first_ticket = @participant.participant_tickets.sole
    other = @owner.orders.create!(status: "draft")
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    other.update_column(:status, "submitted")
    OrderCorrectionLock.set!(true)
    output = StringIO.new

    assert_no_difference "HostelBooking.count" do
      HistoricalOrderCorrectionRunner.new(apply: true, output: output).call
    end
    assert_equal "canceled", @order.reload.status
    assert_equal "canceled", other.reload.status
    assert_equal other, booking.reload.order
    assert_equal 2, @participant.participant_tickets.count
    assert_nil first_ticket.reload.invalidated_at
    assert HistoricalOrderCorrectionNotice.find_by!(user: @owner).ticket_only?
    assert_match "mode ticket_only", output.string
    assert_match "User #{@owner.id}, Orders #{@order.id}, #{other.id},", output.string
  end

  test "overlapping paid hostel bookings are identified in dry run and apply reports" do
    paid_booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 28), mixed_dorm_beds: 1)
    paid_order = paid_booking.order
    paid_order.payments.create!(amount_cents: paid_order.total_cents, description: "Paid booking", status: "paid")
    old_booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), mixed_dorm_beds: 1)
    draft = old_booking.order
    old_booking.product.update_column(:order_id, @order.id)
    draft.destroy!

    [false, true].each do |apply|
      OrderCorrectionLock.set!(true) if apply
      output = StringIO.new
      assert_no_difference "HostelBooking.count" do
        HistoricalOrderCorrectionRunner.new(apply: apply, output: output).call
      end
      assert_match "Hostel booking #{old_booking.id} (24/07/2027–27/07/2027) overlaps", output.string
      assert_match "Hostel booking #{paid_booking.id} (25/07/2027–28/07/2027; Order #{paid_order.id}, submitted; payment statuses: paid)", output.string
      assert_match "HostelBooking product #{old_booking.product.id}: admin_review", output.string
      assert_equal paid_order, paid_booking.reload.order
    end
  end

  test "overlapping bookings in the same historical order report original IDs" do
    first = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), mixed_dorm_beds: 1)
    draft = first.order
    second = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 25), departure_date: Date.new(2027, 7, 28), mixed_dorm_beds: 1)
    [first, second].each { |booking| booking.product.update_column(:order_id, @order.id) }
    draft.destroy!
    [false, true].each do |apply|
      OrderCorrectionLock.set!(true) if apply
      output = StringIO.new
      assert_no_difference "HostelBooking.count" do
        HistoricalOrderCorrectionRunner.new(apply: apply, output: output).call
      end

      assert_match "Hostel booking #{first.id}", output.string
      assert_match "Hostel booking #{second.id}", output.string
      assert_match "same historical Order #{@order.id}", output.string
      assert_equal(apply ? "canceled" : "submitted", @order.reload.status)
    end
  end

  test "one old order restores a hostel booking using current pricing" do
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    draft = booking.order
    booking.product.update_column(:order_id, @order.id)
    draft.destroy!
    OrderCorrectionLock.set!(true)

    assert_difference "HostelBooking.count", 1 do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end
    replacement = @owner.hostel_bookings.where.not(id: booking.id).sole
    assert replacement.order.draft?
    assert_equal 1, replacement.mixed_dorm_beds
    assert_equal Date.current, replacement.priced_on
    assert_equal @order, booking.reload.order
  end

  test "a non-ticket restoration failure keeps all original products and reports ticket-only fallback" do
    donation = Donation.create!(participant: @participant, show_in_sponsor_list: true)
    temporary_draft = @owner.draft_order!
    product = Product.create!(order: temporary_draft, productable: donation, price_cents: 2_500)
    product.update_column(:order_id, @order.id)
    temporary_draft.destroy!
    OrderCorrectionLock.set!(true)
    output = StringIO.new

    previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "false"
    assert_no_difference "Donation.count" do
      HistoricalOrderCorrectionRunner.new(apply: true, output: output).call
    end

    assert @order.reload.cancelled?
    assert_equal @order, product.reload.order
    assert_not_nil @participant.reload.draft_ticket
    assert HistoricalOrderCorrectionNotice.find_by!(user: @owner).ticket_only?
    assert_match "non-Ticket restoration failed", output.string
    assert_match "Donation product #{product.id}: admin_review", output.string
  ensure
    previous_flag ? ENV["FRIENDS_ENABLED"] = previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "a draft with an active payment defers the entire user" do
    draft = @owner.draft_order!
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    draft.payments.create!(amount_cents: draft.total_cents, description: "Checkout", status: "open")
    OrderCorrectionLock.set!(true)
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(apply: true, output: output).call

    assert @order.reload.submitted?
    assert_equal draft, booking.reload.order
    assert_not HistoricalOrderCorrection.exists?(order: @order)
    assert_match "draft #{draft.id} is locked", output.string
  end

  test "an unpaid historical Friends membership can be recreated after its order is canceled" do
    previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    draft = @owner.draft_order!
    original_product = FriendsPurchaseService.add_membership!(order: draft, participant: @participant, tier: "silver",
      actor: @owner, show_badge: true, show_in_sponsor_list: true)
    original = original_product.productable
    original_product.update_column(:order_id, @order.id)
    draft.destroy!
    OrderCorrectionLock.set!(true)

    assert_difference "FriendMembership.count", 1 do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end

    replacement = @participant.friend_memberships.where.not(id: original.id).sole
    assert_equal "silver", replacement.tier
    assert replacement.show_badge?
    assert replacement.show_in_sponsor_list?
    assert replacement.order.draft?
    assert_equal @order, original.reload.order
    assert_nil FriendBenefits.new(@participant).active_membership
  ensure
    previous_flag ? ENV["FRIENDS_ENABLED"] = previous_flag : ENV.delete("FRIENDS_ENABLED")
  end
end
