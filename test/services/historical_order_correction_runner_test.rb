require "test_helper"
require "stringio"
require "ostruct"

class HistoricalOrderCorrectionRunnerTest < ActiveSupport::TestCase
  setup do
    @participant = participants(:unconfirmed)
    @owner = @participant.user
    @order = @participant.order
  end

  test "dry run leaves historical records and baskets unchanged" do
    old_attributes = @order.attributes
    output = StringIO.new
    preview = StringIO.new
    HistoricalOrderCorrectionPreview.new(output: preview).call
    assert_match "User #{@owner.id}, Orders #{@order.id}, draft none: direct conversion to draft possible", preview.string
    assert_no_difference ["Order.count", "Product.count", "ParticipantTicket.count", "HistoricalOrderCorrection.count"] do
      HistoricalOrderCorrectionRunner.new(output: output).call
    end
    assert_equal old_attributes, @order.reload.attributes
    assert_nil @owner.orders.drafts.first
    assert_match "Will convert Order #{@order.id}, User #{@owner.id} to draft, containing Ticket #{@participant.participant_tickets.sole.id}", output.string
    assert_no_match(/containing .*HostelBooking/, output.string)
    assert_no_match(/product \d+/i, output.string)
    assert_no_match(/mode full|Admin review required for Order #{@order.id}/, output.string)
    assert_summary output, dry_run: true, orders: 0, converted: 1, restored: 0, review: 0, tickets: 0
  end

  test "apply requires maintenance lock and preserves original tickets" do
    assert_raises(RuntimeError) { HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call }
    OrderCorrectionLock.set!(true)
    old_ticket = @participant.participant_tickets.sole
    original_product = old_ticket.product
    output = StringIO.new
    HistoricalOrderCorrectionRunner.new(apply: true, output: output).call
    assert_equal "draft", @order.reload.status
    assert_nil old_ticket.reload.invalidated_at
    assert_equal @order, original_product.reload.order
    assert_equal old_ticket, @participant.reload.draft_ticket
    assert_match "Converted Order #{@order.id}, User #{@owner.id} to draft, containing Ticket #{old_ticket.id}.", output.string
    assert_no_match "temporary dry-run ID", output.string
    assert_summary output, dry_run: false, orders: 0, converted: 1, restored: 0, review: 0, tickets: 0
    assert_equal "unconfirmed", @participant.reload.status
    assert_not HistoricalOrderCorrection.exists?(order: @order)
    assert_not HistoricalOrderCorrectionNotice.find_by!(user: @owner).ticket_only?
    assert OrderCorrectionLock.enabled?
    assert_no_difference ["Order.count", "Product.count", "ParticipantTicket.count", "HistoricalOrderCorrection.count"] do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end
  end

  test "verified failed Mollie attempts and products remain on the canceled historical order" do
    old_ticket = @participant.participant_tickets.sole
    old_product = old_ticket.product
    payment = @order.payments.create!(amount_cents: @order.total_cents, description: "Historical", status: "failed", mollie_payment_id: "tr_conversion")
    payment.update_column(:order_snapshot, nil)
    original_get = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |id| OpenStruct.new(id: id, status: "failed") }
    OrderCorrectionLock.set!(true)
    preview = StringIO.new
    HistoricalOrderCorrectionPreview.new(output: preview).call
    assert_match "User #{@owner.id}, Orders #{@order.id}, draft none: full restoration requires eligibility and availability checks", preview.string

    output = StringIO.new
    assert_no_difference -> { Payment.where(order_id: @owner.orders.select(:id)).count } do
      assert_difference [-> { @owner.orders.count }, -> { Product.joins(:order).where(orders: { user_id: @owner.id }).count },
        -> { @participant.participant_tickets.count }], 1 do
        HistoricalOrderCorrectionRunner.new(apply: true, output: output).call
      end
    end

    assert @order.reload.cancelled?
    assert_equal @order, old_product.reload.order
    assert_equal old_product, old_ticket.reload.product
    assert_equal @order, payment.reload.order
    assert_equal "failed", payment.status
    assert_equal "tr_conversion", payment.mollie_payment_id
    assert_equal old_product.price_cents, payment.amount_cents
    replacement = @participant.reload.draft_ticket
    assert_not_nil replacement
    assert_not_equal old_ticket.id, replacement.id
    assert replacement.order.draft?
    correction_item = HistoricalOrderCorrection.find_by!(order: @order).historical_order_correction_items.sole
    assert_equal old_product, correction_item.original_product
    assert_equal replacement.product, correction_item.replacement_product
    assert_match "Corrected Order #{@order.id}, User #{@owner.id}", output.string
    payment.sync_from_mollie!(OpenStruct.new(status: "paid"))
    assert_equal "failed", payment.reload.status
    assert payment.reconciliation_required?
    assert replacement.reload.order.draft?
  ensure
    Mollie::Payment.define_singleton_method(:get, &original_get) if original_get
  end

  test "an empty draft with payment history is kept and uses cancellation instead" do
    draft = @owner.draft_order!
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    payment = draft.payments.create!(amount_cents: draft.total_cents, description: "Past checkout", status: "failed")
    draft.remove_basket_product!(booking.product.id)
    OrderCorrectionLock.set!(true)

    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call

    assert @order.reload.cancelled?
    assert_equal draft, payment.reload.order
    assert_equal draft, @participant.reload.draft_ticket.order
  end

  test "converted ticket uses the participant's current attendance and is repriced on basket review" do
    original = @participant.participant_tickets.sole
    original_price = original.product.price_cents
    @participant.update_columns(first_week: false, weekend: true, second_week: false)
    OrderCorrectionLock.set!(true)

    HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    OrderRepricingService.call(order: @order.reload)

    replacement = @participant.reload.draft_ticket
    assert_equal "weekend_only", replacement.participant.attendance_option
    assert_equal CongressPassPricing.new(attendance_option: "weekend_only", age_group: @participant.age_group, payment_date: Date.current).price_cents,
      replacement.product.price_cents
    assert_not_equal original_price, original.product.reload.price_cents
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
    assert_match "Corrected Order #{@order.id}, User #{@owner.id}:", output.string
    assert_match "Corrected Order #{other.id}, User #{@owner.id}: containing HostelBooking #{booking.id}", output.string
    assert_match "No replacements added from Order #{other.id}.", output.string
    assert_match "Admin review required for Order #{other.id}: not recreated: HostelBooking #{booking.id}; multiple eligible historical Orders", output.string
    assert_summary output, dry_run: false, orders: 2, restored: 0, review: 2, tickets: 1
  end

  test "report lists retained products and conversion replaces an empty draft" do
    previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    draft = booking.order
    donations = 2.times.map do
      donation = Donation.create!(participant: @participant)
      draft.products.create!(productable: donation, price_cents: 2_500)
      donation
    end
    membership = FriendMembership.create!(participant: @participant, tier: "silver")
    draft.products.create!(productable: membership)
    draft.products.update_all(order_id: @order.id)
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(output: output).call

    line = output.string.lines.find { |entry| entry.start_with?("Will convert Order #{@order.id}, User #{@owner.id} to draft,") }
    assert_includes line, "containing Ticket #{@participant.participant_tickets.sole.id}"
    assert_includes line, "HostelBooking #{booking.id}"
    assert_includes line, "Donations #{donations.map(&:id).join(', ')}"
    assert_includes line, "Membership #{membership.id}"
    assert_equal 0, draft.reload.products.count
    assert_summary output, dry_run: true, orders: 0, converted: 1, restored: 0, review: 0, tickets: 0

    OrderCorrectionLock.set!(true)
    output = StringIO.new
    HistoricalOrderCorrectionRunner.new(apply: true, output: output).call
    assert_not Order.exists?(draft.id)
    assert @order.reload.draft?
    assert_equal @order, booking.reload.order
    assert_equal @order, membership.reload.order
    assert_no_match(/product \d+/i, output.string)
    assert_summary output, dry_run: false, orders: 0, converted: 1, restored: 0, review: 0, tickets: 0
  ensure
    previous_flag ? ENV["FRIENDS_ENABLED"] = previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  test "report does not claim a draft is created when no ticket is eligible" do
    @participant.update_column(:admin_status, "canceled")
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(output: output).call

    assert_match "containing Ticket #{@participant.participant_tickets.sole.id}.", output.string
    assert_match "No replacements will be added from Order #{@order.id}.", output.string
    assert_match "Not recreated: Ticket #{@participant.participant_tickets.sole.id} (registration canceled by an Admin).", output.string
    assert_nil @owner.orders.drafts.first
    assert_summary output, dry_run: true, orders: 1, restored: 0, review: 0, incomplete: 1, tickets: 0
  end

  test "report identifies an existing draft ticket as retained rather than recreated" do
    draft = @owner.draft_order!
    existing = draft.add_participant_ticket!(@participant)
    output = StringIO.new

    assert_no_difference "ParticipantTicket.count" do
      HistoricalOrderCorrectionRunner.new(output: output).call
    end

    assert_match "No replacements will be added from Order #{@order.id}.", output.string
    assert_match "Already in draft Order #{draft.id}: Ticket #{existing.id} (retained).", output.string
    assert_no_match "Admin review required for Order #{@order.id}", output.string
    assert_summary output, dry_run: true, orders: 1, restored: 1, review: 0, tickets: 0
  end

  test "report marks a ticket reused by another historical order as temporary during a dry run" do
    draft = @owner.draft_order!
    second_ticket = draft.add_participant_ticket!(@participant)
    second_order = second_ticket.order
    second_order.update_column(:status, "submitted")
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(output: output).call

    created = output.string.match(/Will create draft Order (\d+) \(temporary dry-run ID\), containing replacement Ticket (\d+)/)
    assert_not_nil created
    assert_match "Will cancel Order #{second_order.id}, User #{@owner.id}: containing Ticket #{second_ticket.id}.", output.string
    assert_match "Already in draft Order #{created[1]} (temporary dry-run ID): Ticket #{created[2]} (retained; includes temporary dry-run IDs).", output.string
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
      assert_match "Admin review required for Order #{@order.id}: not recreated: HostelBooking #{old_booking.id}", output.string
      assert_summary output, dry_run: !apply, orders: 1, restored: 0, review: 1, tickets: 1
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

  test "converted hostel booking uses current pricing on basket review" do
    booking = @owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    draft = booking.order
    booking.product.update_column(:order_id, @order.id)
    draft.destroy!
    OrderCorrectionLock.set!(true)

    assert_no_difference "HostelBooking.count" do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end
    assert booking.reload.order.draft?
    OrderRepricingService.call(order: @order.reload)
    assert_equal Date.current, booking.reload.priced_on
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
    assert_match "Admin review required for Order #{@order.id}: not recreated: Donation #{donation.id}", output.string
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

  test "unresolved orders defer and identify the same user's otherwise eligible orders" do
    owner = users(:one)
    unresolved = orders(:one)
    eligible = orders(:three)
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(output: output).call

    assert_match "Skip Order #{unresolved.id}, User #{owner.id}: active or unresolved payment", output.string
    assert_match "Summary for User #{owner.id}: unresolved Order #{unresolved.id}; correction deferred for otherwise eligible Order #{eligible.id}.", output.string
    assert_no_match "Skip User #{owner.id}: unresolved", output.string
    assert eligible.reload.submitted?

    booking = owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    another_unresolved = booking.order
    another_unresolved.payments.create!(amount_cents: another_unresolved.total_cents, description: "Checkout", status: "open")
    another_unresolved.update_column(:status, "submitted")
    OrderCorrectionLock.set!(true)
    output = StringIO.new

    HistoricalOrderCorrectionRunner.new(apply: true, output: output).call

    assert_match "Summary for User #{owner.id}: unresolved Orders #{[unresolved.id, another_unresolved.id].sort.join(', ')}; correction deferred for otherwise eligible Order #{eligible.id}.", output.string
    assert eligible.reload.submitted?
    assert_not HistoricalOrderCorrection.exists?(order: eligible)
  end

  test "conversion retains an unpaid historical Friends membership" do
    previous_flag = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    draft = @owner.draft_order!
    original_product = FriendsPurchaseService.add_membership!(order: draft, participant: @participant, tier: "silver",
      actor: @owner, show_badge: true, show_in_sponsor_list: true)
    original = original_product.productable
    original_product.update_column(:order_id, @order.id)
    draft.destroy!
    OrderCorrectionLock.set!(true)

    assert_no_difference "FriendMembership.count" do
      HistoricalOrderCorrectionRunner.new(apply: true, output: StringIO.new).call
    end

    assert_equal "silver", original.tier
    assert original.show_badge?
    assert original.show_in_sponsor_list?
    assert original.reload.order.draft?
    assert_equal @order, original.reload.order
    assert_nil FriendBenefits.new(@participant).active_membership
  ensure
    previous_flag ? ENV["FRIENDS_ENABLED"] = previous_flag : ENV.delete("FRIENDS_ENABLED")
  end

  private

  def assert_summary(output, dry_run:, orders:, restored:, review:, tickets:, converted: 0, hostels: 0, donations: 0, memberships: 0, incomplete: 0)
    incomplete_line = "  Not fully restored (no Admin review): #{incomplete}\n" if incomplete.positive?
    assert_includes output.string, <<~SUMMARY
      Summary: Canceled orders: #{orders}#{' (dry run)' if dry_run}
        Converted to draft: #{converted}
        Fully restored: #{restored}
        Admin review required: #{review}
      #{incomplete_line}  Replacement Tickets: #{tickets}
        Replacement HostelBookings: #{hostels}
        Replacement Donations: #{donations}
        Replacement Memberships: #{memberships}
    SUMMARY
  end
end
