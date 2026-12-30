require "test_helper"
require Rails.root.join("db/migrate/20261220000001_backfill_product_initial_states").to_s

class BackfillProductInitialStatesTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  parallelize(workers: 1)

  setup do
    @previous_friends_enabled = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    Payment.where(status: "paid").update_all(status: "failed")
    @participant = participants(:three).dup
    @participant.uuid = SecureRandom.uuid
    @participant.egd_pin = nil
    @participant.save!
    @order = @participant.order
    @booking = @participant.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24),
      departure_date: Date.new(2027, 7, 26), single_rooms: 1, breakfasts: 1)
    @donation = Donation.create!(participant: @participant, show_in_sponsor_list: true)
    @order.products.create!(productable: @donation, price_cents: 2_500)
    @membership = FriendMembership.create!(participant: @participant, tier: "bronze", show_badge: true, show_in_sponsor_list: true)
    @order.products.create!(productable: @membership)
    @paid_at = 1.day.from_now
    @snapshot = PaymentOrderSnapshot.capture(@order)
    @payment_id = Payment.insert_all!([{ order_id: @order.id, provider: "manual", status: "paid", payment_method: "cash",
      description: "Historical purchase", payment_date: Date.current, amount_cents: @order.total_cents,
      amount_refunded_cents: @order.total_cents, amount_charged_back_cents: 0, order_snapshot: @snapshot,
      created_at: @paid_at, updated_at: @paid_at }], returning: %w[id]).rows.first.first
    # Nontransactional concurrency tests can leave audit versions after fixture
    # sequences are reset; this inserted historical payment has no audit rows.
    PaperTrail::Version.where(item_type: "Payment", item_id: @payment_id).delete_all
  end

  teardown do
    ENV["FRIENDS_ENABLED"] = @previous_friends_enabled
  end

  test "backfills all four types, including fully refunded orders, without changing financial records" do
    original_payment = Payment.find(@payment_id).attributes
    original_products = @order.products.order(:id).map(&:attributes)
    payment_count = Payment.count
    assert_no_emails do
      BackfillProductInitialStates.new.migrate(:up)
    end
    assert_equal 4, ProductAdjustment.where(product_id: @order.products.select(:id), sequence: 0).count
    ProductAdjustment.where(product_id: @order.products.select(:id), sequence: 0).pluck(:new_state).each do |state|
      assert state.fetch("product_properties").present?
      assert_empty state.keys & %w[product_id order_id original_state]
    end
    assert_equal original_payment, Payment.find(@payment_id).attributes
    assert_equal payment_count, Payment.count
    assert_equal original_products, @order.products.reload.order(:id).map(&:attributes)
    BackfillProductInitialStates.new.migrate(:up)
    assert_equal 4, ProductAdjustment.where(product_id: @order.products.select(:id), sequence: 0).count
    assert_raises(ActiveRecord::IrreversibleMigration) { BackfillProductInitialStates.new.migrate(:down) }
  end

  test "new successful payments are captured after the migration" do
    BackfillProductInitialStates.new.migrate(:up)
    participant = participants(:two).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order = participant.order
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Cash", status: "paid",
      provider: "manual", payment_method: "cash", payment_date: Date.current)
    assert_equal payment.id, order.products.first.product_adjustments.sole.new_state.dig("payment", "id")
  end

  test "backfills paid orders even after a chargeback" do
    Payment.where(id: @payment_id).update_all(amount_refunded_cents: 0, amount_charged_back_cents: @order.total_cents)
    BackfillProductInitialStates.new.migrate(:up)
    assert_equal 4, ProductAdjustment.where(product_id: @order.products.select(:id), sequence: 0).count
  end

  test "recovers the payment date from creation time when the audit object predates the column" do
    payment = payments(:paid_payment)
    ticket = participant_tickets(:two)
    created_at = Time.utc(2026, 8, 24, 23, 55)
    paid_at = created_at + 10.minutes
    [products(:two), ticket, ticket.participant].each do |record|
      record.update_columns(created_at: created_at - 1.day, updated_at: created_at - 1.day)
    end
    payment.update_columns(status: "paid", created_at:, updated_at: paid_at + 1.day,
      payment_date: Date.new(2026, 10, 25), reference: "edited later")
    historical = payment.attributes.except("payment_date").merge("reference" => "original")
    record_payment_history(payment.id, paid_at, historical)

    BackfillProductInitialStates.new.migrate(:up)

    saved_payment = products(:two).product_adjustments.sole.new_state.fetch("payment")
    assert_equal "2026-08-24", saved_payment.fetch("date")
    assert_equal "original", saved_payment.fetch("reference")
    assert_equal Date.new(2026, 10, 25), payment.reload.payment_date
  end

  test "rejects an audit object with an explicitly blank payment date" do
    historical = Payment.find(@payment_id).attributes.merge("payment_date" => nil)
    record_payment_history(@payment_id, @paid_at, historical)

    error = assert_raises(RuntimeError) { BackfillProductInitialStates.new.migrate(:up) }

    assert_includes error.message, "successful payment date is missing"
    assert_empty ProductAdjustment.where(product_id: @order.products.select(:id))
  end

  test "uses audit history when recognition preference changed after payment" do
    old_state = @donation.attributes
    @donation.update_columns(show_in_sponsor_list: false, updated_at: @paid_at + 1.hour)
    PaperTrail::Version.create!(item_type: "Donation", item_id: @donation.id, event: "update",
      object: old_state.to_yaml, created_at: @paid_at + 1.hour)
    BackfillProductInitialStates.new.migrate(:up)
    assert_equal true, @donation.product.product_adjustments.sole.new_state.dig("product_properties", "show_in_sponsor_list")
    assert_equal false, @donation.reload.show_in_sponsor_list
  end

  test "uses checkout attendance even when the participant was subsequently edited" do
    @participant.update_columns(first_week: false, second_week: false, updated_at: @paid_at + 1.hour)
    BackfillProductInitialStates.new.migrate(:up)
    ticket = @order.products.find_by!(productable_type: "ParticipantTicket")
    assert_equal "all_events", ticket.product_adjustments.sole.new_state.dig("product_properties", "attendance_option")
    assert_equal false, @participant.reload.first_week
  end

  test "uses participant history for a legacy ticket with an inherited edit timestamp" do
    Payment.where(id: @payment_id).update_all(order_snapshot: nil)
    ticket = @participant.participant_tickets.sole
    edited_at = @paid_at + 1.hour
    travel_to edited_at do
      @participant.update!(age_group: "12-17")
      ticket.update_column(:updated_at, @participant.updated_at)
    end

    BackfillProductInitialStates.new.migrate(:up)

    initial = ticket.product.product_adjustments.sole.new_state
    assert_equal @participant.id, initial.dig("product_properties", "participant_id")
    assert_equal "18-49", initial.dig("product_properties", "age_group")
    assert_equal "12-17", @participant.reload.age_group
  end

  test "uses the historical product prices when a legacy mixed order matches the paid amount" do
    Payment.where(id: @payment_id).update_all(order_snapshot: nil)
    product = @donation.product
    old_attributes = product.attributes
    product.update_columns(price_cents: 2_700, updated_at: @paid_at + 1.hour)
    PaperTrail::Version.create!(item_type: "Product", item_id: product.id, event: "update",
      object: old_attributes.to_yaml, created_at: @paid_at + 1.hour)

    BackfillProductInitialStates.new.migrate(:up)

    historical_prices = ProductAdjustment.where(product_id: @order.products.select(:id)).pluck(:product_id, :new_state)
      .to_h { |id, state| [id, state.fetch("price_cents")] }
    assert_equal @snapshot.fetch("products").to_h { |line| [line.fetch("id"), line.fetch("price_cents")] }, historical_prices
    assert_equal 2_700, product.reload.price_cents
  end

  test "rejects a legacy mixed order when its historical prices do not match the payment" do
    Payment.where(id: @payment_id).update_all(order_snapshot: nil, amount_cents: @order.total_cents + 1)

    error = assert_raises(RuntimeError) { BackfillProductInitialStates.new.migrate(:up) }
    assert_match(/Product #{@donation.product.id}: historical product prices do not add up to paid amount/, error.message)
    assert_empty ProductAdjustment.where(product_id: @order.products.select(:id))
  end

  test "reports uncertain product and rolls back all snapshots" do
    broken = @snapshot.deep_dup
    broken.fetch("products").find { |line| line["type"] == "FriendMembership" }.fetch("details").delete("benefits_version")
    Payment.where(id: @payment_id).update_all(order_snapshot: broken)
    error = assert_raises(RuntimeError) do
      ActiveRecord::Base.transaction(requires_new: true) { BackfillProductInitialStates.new.migrate(:up) }
    end
    assert_match(/Product #{@membership.product.id}: membership details differ/, error.message)
    assert_equal 0, ProductAdjustment.where(product_id: @order.products.select(:id)).count
  end

  private

  def record_payment_history(payment_id, paid_at, historical)
    PaperTrail::Version.create!(item_type: "Payment", item_id: payment_id, event: "update",
      object_changes: { "status" => %w[open paid] }.to_yaml, created_at: paid_at)
    PaperTrail::Version.create!(item_type: "Payment", item_id: payment_id, event: "update",
      object: historical.to_yaml, created_at: paid_at + 1.hour)
  end
end
