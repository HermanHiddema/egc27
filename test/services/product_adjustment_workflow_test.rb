require "test_helper"
require_relative "../support/product_adjustment_records"

class ProductAdjustmentWorkflowTest < ActiveSupport::TestCase
  include ProductAdjustmentRecords

  setup do
    @product = products(:four)
    @payment = payments(:manual_payment)
    @initial = capture_initial_state(@product)
    @workflow = ProductAdjustmentWorkflow.new(product: @product, admin: users(:admin))
  end

  test "ticket changes use the original rate and preserve the paid transaction through later adjustments" do
    original_state = @initial.new_state.deep_dup
    facts = financial_values(@product)
    first = apply(@workflow, "change", Date.new(2027, 3, 15), "attendance_option" => "first_week_plus_weekend")
    assert_equal 3000, first.refund_cents
    assert_equal 19_000, first.previous_state["reference_price_cents"]
    assert_equal 13_000, first.new_state["reference_price_cents"]
    assert_equal "all_events", @product.productable.participant.reload.attendance_option
    assert_equal "first_week_plus_weekend", @product.productable.reload.attendance_option
    assert_equal "first_week_plus_weekend", @product.productable.participant.effective_attendance_option
    assert @product.productable.valid_admission?

    second = apply(@workflow, "change", Date.new(2027, 5, 15), "attendance_option" => "weekend_only")
    assert_equal 2000, second.refund_cents
    assert_equal 3000, second.calculation_inputs["prior_expected_refunds_cents"]
    assert_equal 13_000, second.previous_state["reference_price_cents"]
    assert_equal 5000, second.new_state["reference_price_cents"]

    last = apply(@workflow, "cancellation", Date.new(2027, 6, 1))
    assert_equal 1250, last.refund_cents
    assert_equal [1, 2, 3], [first, second, last].map(&:sequence)
    assert_equal original_state, @initial.reload.new_state
    assert_equal facts, financial_values(@product)
    assert_equal "weekend_only", @product.productable.reload.attendance_option
    assert_equal "canceled", @product.productable.participant.reload.status
    assert_not @product.productable.valid_admission?
    assert_not @product.productable.provisional?
    assert @product.productable.participant.can_purchase_ticket?
  end

  test "Early Bird purchase in March keeps its 220 euro price and records the 30 euro refund" do
    ticket = nil
    travel_to Date.new(2027, 1, 15) do
      ticket = participants(:three).add_ticket_to_draft_order!
      pay_adjustment_order(ticket.order)
    end
    product = ticket.product.reload
    facts = financial_values(product)
    refund = apply(ProductAdjustmentWorkflow.new(product:, admin: users(:admin)), "change", Date.new(2027, 3, 15),
      "attendance_option" => "first_week_plus_weekend")
    assert_equal [22_000, 16_000, 3000], [refund.previous_state["reference_price_cents"], refund.new_state["reference_price_cents"], refund.refund_cents]
    assert_equal "early", refund.calculation_inputs.dig("pricing_basis", "period")
    assert_equal facts, financial_values(product)
  end

  test "cancellation preserves descriptive fields and records application time separately even at zero percent" do
    productable = @product.productable.attributes
    facts = financial_values(@product)
    travel_to Time.zone.local(2027, 7, 8, 10, 30) do
      assert_no_difference ["Refund.count", "Payment.count", "Chargeback.count"] do
        preview = @workflow.preview(type: "cancellation", effective_date: Date.new(2027, 7, 1), reason: "Unable to attend")
        adjustment = @workflow.apply!(@workflow.confirmation_for(preview))
        assert_equal 0, adjustment.refund_cents
        assert_equal Date.new(2027, 7, 1), adjustment.effective_date
        assert_equal Time.current, @product.reload.canceled_at
        assert_equal Time.current, adjustment.created_at
        assert_equal users(:admin), adjustment.admin
        assert_equal "Unable to attend", adjustment.reason
        assert_equal "applied", adjustment.status
        assert_empty adjustment.settlement_references
        assert_equal false, adjustment.previous_state["canceled"]
        assert_equal true, adjustment.new_state["canceled"]
        assert_equal adjustment.previous_state.fetch("product_properties"), adjustment.new_state.fetch("product_properties")
      end
    end
    assert_equal productable, @product.productable.reload.attributes
    assert_equal facts, financial_values(@product)
    assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.preview(type: "change", effective_date: Date.current) }
    assert_raises(ActiveRecord::RecordInvalid) do
      ProductAdjustment.create_next!(product: @product, adjustment_type: "change", admin: users(:admin),
        effective_date: Date.current, status: "pending")
    end
  end

  test "each allowed attendance reduction is recognized and unrelated or increasing changes are refused" do
    ticket = @product.productable
    eligible = {
      "all_events" => %w[first_week_plus_weekend weekend_plus_second_week weekend_only],
      "first_week_plus_weekend" => %w[weekend_only],
      "weekend_plus_second_week" => %w[weekend_only],
      "weekend_only" => []
    }
    eligible.each do |current, options|
      ticket.attendance_option_override = current
      assert_equal options.sort, ProductAdjustmentWorkflow.attendance_options(ticket).sort
    end
    date = Date.new(2027, 1, 31)
    apply(@workflow, "change", date, "attendance_option" => "first_week_plus_weekend")
    %w[all_events weekend_plus_second_week first_week_plus_weekend].each do |option|
      assert_raises(ProductAdjustmentWorkflow::Invalid) do
        @workflow.preview(type: "change", effective_date: date, changes: { attendance_option: option })
      end
    end
    assert_raises(ProductAdjustmentWorkflow::Invalid) do
      @workflow.preview(type: "change", effective_date: date, changes: { attendance_option: "weekend_only", age_group: "0-11" })
    end
  end

  test "confirmation rejects a date that predates an adjustment applied after preview" do
    travel_to Time.zone.local(2027, 5, 20, 12) do
      preview = @workflow.preview(type: "cancellation", effective_date: Date.new(2027, 5, 1))
      token = @workflow.confirmation_for(preview)
      date = Date.new(2027, 5, 15)
      apply(@workflow, "change", date, "attendance_option" => "weekend_only")

      assert_no_difference "ProductAdjustment.count" do
        error = assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.apply!(token) }
        assert_includes error.message, "on or after 15/05/2027"
      end
      assert_not @product.reload.canceled?

      cancellation = apply(@workflow, "cancellation", date)
      assert_equal date, cancellation.effective_date
      assert @product.reload.canceled?
    end
  end

  test "hostel changes shorten stays and reduce breakfasts at original rates without changing rooms" do
    booking = nil
    travel_to(Date.new(2027, 1, 15)) { booking = hostel_booking }
    product = booking.product
    initial = product.product_adjustments.find_by!(sequence: 0).new_state
    facts = financial_values(product)
    old_booking_amount = booking.amount_cents
    old_rates = booking.attributes.slice("single_room_price_cents", "female_dorm_bed_price_cents", "priced_on")
    rooms = booking.attributes.slice(*HostelBooking::ROOM_TYPES)
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))

    first = apply(workflow, "change", Date.new(2027, 3, 15), "arrival_date" => "2027-07-26", "breakfasts" => 1)
    assert_equal [74_680, 35_370, 19_655], [first.previous_state["reference_price_cents"], first.new_state["reference_price_cents"], first.refund_cents]
    assert_equal rooms, first.previous_state.fetch("product_properties").slice(*rooms.keys)
    assert_equal rooms, first.new_state.fetch("product_properties").slice(*rooms.keys)
    assert_equal rooms, booking.reload.attributes.slice(*rooms.keys)
    assert_equal 1, booking.breakfasts
    assert_equal 2, booking.nights

    second = apply(workflow, "change", Date.new(2027, 5, 1), "breakfasts" => 0)
    assert_equal [35_370, 33_400, 493], [second.previous_state["reference_price_cents"], second.new_state["reference_price_cents"], second.refund_cents]
    assert_equal 2, booking.reload.nights
    assert_equal 0, booking.breakfasts

    third = apply(workflow, "change", Date.new(2027, 7, 1), "departure_date" => "2027-07-27")
    assert_equal [33_400, 16_700, 0], [third.previous_state["reference_price_cents"], third.new_state["reference_price_cents"], third.refund_cents]
    assert_equal 1, booking.reload.nights
    assert_equal rooms, booking.attributes.slice(*rooms.keys)
    assert_equal facts, financial_values(product)
    assert_equal old_booking_amount, booking.reload.amount_cents
    assert_equal old_rates, booking.attributes.slice(*old_rates.keys)
    assert_equal initial, product.product_adjustments.find_by!(sequence: 0).new_state
    assert_includes HostelBooking.active_bookings, booking
  end

  test "hostel rejects shifts extensions invalid stays and invalid breakfast quantities" do
    booking = hostel_booking
    workflow = ProductAdjustmentWorkflow.new(product: booking.product, admin: users(:admin))
    {
      { departure_date: "2027-08-03" } => /within the current stay/,
      { arrival_date: "2027-07-29", departure_date: "2027-07-30" } => /within the current stay/,
      { arrival_date: "2027-07-23" } => /can not be before 24 July 2027/,
      { departure_date: "2027-08-09" } => /can not be after 8 August 2027/,
      { arrival_date: "2027-07-28" } => /must be after the arrival date/,
      { arrival_date: "2027-07-29" } => /must be after the arrival date/,
      { breakfasts: 3 } => /Breakfast quantities can only decrease/,
      { breakfasts: 4, arrival_date: "2027-07-25" } => /can not be more than the number of beds \(3\)/,
      { breakfasts: -1 } => /must be a whole number/,
      { breakfasts: 2 } => /Reduce at least one part/
    }.each do |changes, message|
      error = assert_raises(ProductAdjustmentWorkflow::Invalid, changes.inspect) do
        workflow.preview(type: "change", effective_date: Date.current, changes:)
      end
      assert_match message, error.message
    end
    assert_equal 1, booking.product.product_adjustments.count
  end

  test "hostel rejects room changes even when they accompany a shorter stay" do
    booking = hostel_booking
    workflow = ProductAdjustmentWorkflow.new(product: booking.product, admin: users(:admin))
    [{ single_rooms: 1 }, { female_dorm_beds: 0, mixed_dorm_beds: 1 }, { double_rooms: 1 }].each do |rooms|
      error = assert_raises(ProductAdjustmentWorkflow::Invalid) do
        workflow.preview(type: "change", effective_date: Date.current, changes: rooms.merge(arrival_date: "2027-07-25"))
      end
      assert_equal "Only stay dates and breakfasts can change.", error.message
    end
    assert_equal 1, booking.product.product_adjustments.count
  end

  test "cancel hostel booking at 25 percent and retain the stay in financial history" do
    booking = hostel_booking
    product = booking.product
    attributes = booking.attributes
    adjustment = apply(ProductAdjustmentWorkflow.new(product:, admin: users(:admin)), "cancellation", Date.new(2027, 6, 30))
    assert_equal (product.price_cents + 2) / 4, adjustment.refund_cents
    assert_equal attributes, booking.reload.attributes
    assert booking.booking_canceled?
    assert booking.paid?
    assert_not booking.payable?
    assert_not booking.order.cancelled?
    assert_not_includes HostelBooking.active_bookings, booking
  end

  test "Friends membership and donation cancellations remove recognition but retain data" do
    with_friends_enabled do
      participant = participants(:four)
      user = participant.user
      donation = FriendsPurchaseService.add_donation!(order: user.draft_order!, participant:, amount_cents: 5000,
        actor: user, show_in_sponsor_list: true).productable
      membership = FriendsPurchaseService.add_membership!(order: user.draft_order!, participant:, tier: "bronze",
        actor: user, show_in_sponsor_list: true, show_badge: true).productable
      pay_adjustment_order(user.draft_order!)

      assert_equal :valid, donation.reload.qualifying_payment_status
      assert_equal membership, FriendBenefits.new(participant).active_membership
      [donation, membership].each do |item|
        attributes = item.attributes
        facts = financial_values(item.product)
        workflow = ProductAdjustmentWorkflow.new(product: item.product, admin: users(:admin))
        assert_raises(ProductAdjustmentWorkflow::Invalid) { workflow.preview(type: "change", effective_date: Date.current) }
        adjustment = apply(workflow, "cancellation", Date.new(2027, 1, 31))
        assert_equal item.product.price_cents, adjustment.refund_cents
        assert_equal attributes, item.reload.attributes
        assert_equal "Canceled", item.purchase_status
        assert_equal :invalid, item.qualifying_payment_status
        assert_equal facts, financial_values(item.product)
      end
      assert_nil FriendBenefits.new(participant).active_membership
      assert_empty FriendBenefits.new(participant).combined_entitlements
    end
  end

  test "canceling one ticket preserves a different qualifying ticket and the admin override" do
    participant = @product.productable.participant
    replacement = nil
    participant.user.draft_order!.with_lock do
      replacement = participant.participant_tickets.create!
    end
    assert replacement.provisional?
    apply(@workflow, "cancellation", Date.new(2027, 1, 31))
    assert_equal "email_confirmed", participant.reload.status
    pay_adjustment_order(replacement.order)
    assert_equal "paid", participant.reload.status
    participant.update!(admin_status: "canceled")
    assert_equal "canceled", participant.reload.status
    assert replacement.reload.valid_admission?
    visitor = participants(:three)
    visitor.update!(participant_type: "visitor")
    assert_equal "email_confirmed", visitor.status
  end

  test "unpaid Products invalidated tickets and Products with pending adjustments cannot be adjusted" do
    unpaid = ProductAdjustmentWorkflow.new(product: products(:one), admin: users(:admin))
    assert_raises(ProductAdjustmentWorkflow::Invalid) { unpaid.preview(type: "cancellation", effective_date: Date.current) }
    @product.productable.invalidate_admission!
    assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.preview(type: "cancellation", effective_date: Date.current) }
    @product.productable.update_columns(invalidated_at: nil)
    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "pending",
      admin: users(:admin), effective_date: Date.current)
    assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.preview(type: "cancellation", effective_date: Date.current) }
  end

  test "a Payment reversal and reconciliation flag leave an adjustment preview and confirmation unchanged" do
    first = apply(@workflow, "change", Date.new(2027, 3, 15), "attendance_option" => "weekend_only")
    date = Date.new(2027, 3, 16)
    preview = @workflow.preview(type: "cancellation", effective_date: date)
    confirmation = @workflow.confirmation_for(preview)
    @payment.update_columns(amount_refunded_cents: 16_000, amount_charged_back_cents: 3000, reconciliation_required: true)
    assert_not @product.productable.reload.valid_admission?
    assert_equal preview, @workflow.preview(type: "cancellation", effective_date: date)

    cancellation = @workflow.apply!(confirmation)
    assert_equal 2500, cancellation.refund_cents
    assert_equal first.refund_cents + cancellation.refund_cents, @product.reload.expected_adjustment_refunds_cents
    assert_equal [16_000, 3000, true], @payment.reload.attributes.values_at("amount_refunded_cents", "amount_charged_back_cents", "reconciliation_required")
  end

  test "an earlier applied charge increases the recorded refundable value independently of its Payment" do
    product = products(:two)
    initial = capture_initial_state(product)
    properties = initial.new_state.fetch("product_properties")
    upgraded = properties.merge("attendance_option" => "first_week_plus_weekend")
    date = Date.new(2027, 1, 31)
    charge_order = product.order.user.draft_order!
    charge_order.update_columns(status: "submitted")
    charge_id = Payment.insert!({ order_id: charge_order.id, status: "paid", provider: "manual", amount_cents: 8000,
      description: "Historical adjustment charge", payment_date: date }, returning: ["id"]).rows.sole.sole
    ProductAdjustment.create_next!(product:, status: "applied", adjustment_type: "change", admin: users(:admin),
      effective_date: date, previous_state: { product_properties: properties }, new_state: { product_properties: upgraded },
      additional_charge_cents: 8000, settlement_references: { payment_id: charge_id })
    product.productable.update!(attendance_option_override: "first_week_plus_weekend")
    workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))

    Payment.where(id: charge_id).update_all(status: "failed")
    adjustment = apply(workflow, "cancellation", date)
    assert_equal 13_000, adjustment.refund_cents
    assert_equal 8000, adjustment.calculation_inputs["applied_charge_cents"]
    assert_equal 5000, product.reload.price_cents
    assert_equal 8000, Payment.find(charge_id).amount_cents
  end

  test "an earlier adjustment keeps its expected refund after an actual refund is recorded" do
    original = @initial.new_state.fetch("product_properties")
    reduced = original.merge("attendance_option" => "weekend_only")
    @product.productable.update!(attendance_option_override: "weekend_only")
    refund = Refund.create!(payment: @payment, settlement: settlements(:paid_out), mollie_refund_id: "re_adjustment1",
      status: "refunded", amount_cents: 12_000)
    @payment.update_columns(amount_refunded_cents: 12_000)
    earlier = ProductAdjustment.create_next!(product: @product, status: "applied", adjustment_type: "change",
      admin: users(:admin), effective_date: Date.new(2027, 1, 15),
      previous_state: { product_properties: original }, new_state: { product_properties: reduced },
      refund_cents: 14_000, settlement_references: { refund_ids: [refund.id] })

    cancellation = apply(@workflow, "cancellation", Date.new(2027, 1, 31))
    assert_equal 14_000, cancellation.calculation_inputs["prior_expected_refunds_cents"]
    assert_equal 5000, cancellation.refund_cents
    assert_equal 14_000, earlier.reload.refund_cents
    assert_equal({ "refund_ids" => [refund.id] }, earlier.settlement_references)
    assert_equal 12_000, @payment.reload.amount_refunded_cents
  end

  test "a mixed Order refund and chargeback leave the expected cancellation refund of each Product unchanged" do
    user = users(:one)
    bookings = 2.times.map do
      user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 26), single_rooms: 1)
    end
    tickets = 2.times.map do
      participant = participants(:one).dup
      participant.assign_attributes(uuid: SecureRandom.uuid, egd_pin: nil)
      participant.save!
      participant.add_ticket_to_draft_order!
    end
    order = bookings.first.order
    assert_equal order.products.pluck(:id).sort, [*bookings, *tickets].map { |item| item.product.id }.sort
    payment = pay_adjustment_order(order)
    refund = settlements(:paid_out).refunds.create!(payment:, mollie_refund_id: "re_mixed_order", status: "refunded", amount_cents: 1500)
    chargeback = settlements(:paid_out).chargebacks.create!(payment:, mollie_chargeback_id: "chb_mixed_order", amount_cents: 3000)
    payment.update_columns(amount_refunded_cents: 1500, amount_charged_back_cents: 3000)
    actual_records = [payment, refund, chargeback].map { |record| record.reload.attributes }

    assert_no_difference ["Payment.count", "Refund.count", "Chargeback.count"] do
      order.products.each do |product|
        workflow = ProductAdjustmentWorkflow.new(product:, admin: users(:admin))
        adjustment = apply(workflow, "cancellation", Date.new(2027, 1, 31))
        assert_equal product.price_cents, adjustment.refund_cents
        assert_equal product.price_cents, product.reload.expected_adjustment_refunds_cents
        assert_empty adjustment.settlement_references
        assert product.canceled?
      end
    end
    assert_equal actual_records, [payment, refund, chargeback].map { |record| record.reload.attributes }
  end

  test "failed entitlement write rolls back the adjustment and leaves the original transaction intact" do
    proposal = @workflow.preview(type: "change", effective_date: Date.current, changes: { attendance_option: "weekend_only" })
    original = financial_values(@product)
    reject_save = -> { throw :abort }
    ParticipantTicket.set_callback(:save, :before, reject_save)
    assert_no_difference "ProductAdjustment.count" do
      assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.apply!(@workflow.confirmation_for(proposal)) }
    end
    assert_nil @product.productable.reload.attendance_option_override
    assert_equal original, financial_values(@product)
  ensure
    ParticipantTicket.skip_callback(:save, :before, reject_save) if reject_save
  end

  test "failed adjustment write leaves the product uncanceled and the preview can be retried" do
    proposal = @workflow.preview(type: "cancellation", effective_date: Date.current)
    token = @workflow.confirmation_for(proposal)
    reject_save = -> { throw :abort }
    ProductAdjustment.set_callback(:create, :before, reject_save)
    assert_no_difference "ProductAdjustment.count" do
      assert_raises(ProductAdjustmentWorkflow::Invalid) { @workflow.apply!(token) }
    end
    assert_not @product.reload.canceled?
    ProductAdjustment.skip_callback(:create, :before, reject_save)
    reject_save = nil
    assert_equal 1, @workflow.apply!(token).sequence
  ensure
    ProductAdjustment.skip_callback(:create, :before, reject_save) if reject_save
  end

  private

  def financial_values(product)
    product.reload
    payment = product.order.payments.completed.sole
    [product.price_cents, product.order.total_cents, payment.amount_cents, payment.amount_refunded_cents, payment.amount_charged_back_cents]
  end

  def hostel_booking
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 28),
      single_rooms: 2, female_dorm_beds: 1, breakfasts: 2)
    pay_adjustment_order(booking.order)
    booking.reload
  end

  def apply(workflow, type, effective_date, changes = {})
    proposal = workflow.preview(type:, effective_date:, changes:)
    workflow.apply!(workflow.confirmation_for(proposal))
  end
end
