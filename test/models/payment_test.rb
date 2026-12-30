require "test_helper"
require "ostruct"

# == Schema Information
#
# Table name: payments
#
#  id                        :bigint           not null, primary key
#  amount_cents              :integer          not null
#  amount_charged_back_cents :integer          default(0)
#  amount_refunded_cents     :integer          default(0)
#  confirmation_sent         :boolean          default(FALSE), not null
#  description               :string           not null
#  order_snapshot            :jsonb
#  payment_date              :date
#  payment_method            :string
#  provider                  :string           default("mollie"), not null
#  purchase_context          :jsonb
#  reconciliation_required   :boolean          default(FALSE), not null
#  reference                 :string
#  status                    :string           default("open"), not null
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  mollie_payment_id         :string
#  order_id                  :bigint           not null
#  settlement_id             :bigint
#
# Indexes
#
#  index_payments_on_mollie_payment_id  (mollie_payment_id) UNIQUE
#  index_payments_on_order_id           (order_id)
#  index_payments_on_provider           (provider)
#  index_payments_on_settlement_id      (settlement_id)
#  index_payments_on_status             (status)
#
# Foreign Keys
#
#  fk_rails_...  (order_id => orders.id)
#  fk_rails_...  (settlement_id => settlements.id)
#
class PaymentTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  test "payment captures immutable product and pricing details at creation" do
    order = orders(:three)
    product = order.products.first
    participant = product.productable.participant
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Attempt")

    snapshot = payment.reload.order_snapshot
    assert_equal "EUR", snapshot.fetch("currency")
    assert_equal [{ "id" => product.id, "type" => "ParticipantTicket", "item_id" => product.productable_id,
      "price_cents" => product.price_cents, "details" => {
        "participant_id" => participant.id, "attendance" => participant.attributes.slice("first_week", "second_week", "weekend", "age_group")
      } }], snapshot.fetch("products")

    product.update_column(:price_cents, product.price_cents + 100)
    assert_equal snapshot, payment.reload.order_snapshot
    payment.order_snapshot = { "products" => [] }
    assert_not payment.save
    assert_includes payment.errors[:order_snapshot], "cannot be changed"
  end

  test "valid payment with required attributes" do
    payment = Payment.new(
      participant: participants(:one),
      status: "open",
      amount_cents: 19_000,
      description: "EGC 2027 All events"
    )
    assert payment.valid?
  end

  test "requires an order" do
    payment = Payment.new(status: "open", amount_cents: 19_000, description: "Test")
    assert_not payment.valid?
    assert_includes payment.errors[:order], "must exist"
  end

  test "requires description" do
    payment = Payment.new(participant: participants(:one), status: "open", amount_cents: 19_000)
    assert_not payment.valid?
    assert_includes payment.errors[:description], "can't be blank"
  end

  test "requires positive amount_cents" do
    payment = Payment.new(participant: participants(:one), status: "open", amount_cents: 0, description: "Test")
    assert_not payment.valid?
    assert payment.errors[:amount_cents].any?
  end

  test "validates status inclusion" do
    payment = Payment.new(
      participant: participants(:one),
      status: "invalid",
      amount_cents: 19_000,
      description: "Test"
    )
    assert_not payment.valid?
    assert payment.errors[:status].any?
  end

  test "paid? returns true for paid status" do
    assert payments(:paid_payment).paid?
  end

  test "paid? returns false for open status" do
    assert_not payments(:open_payment).paid?
  end

  test "amount_eur divides cents by 100" do
    payment = payments(:open_payment)
    assert_equal 190.0, payment.amount_eur
  end

  test "amount_formatted returns euro formatted string" do
    payment = payments(:open_payment)
    assert_equal "€ 190.00", payment.amount_formatted
  end

  test "completed scope returns paid payments" do
    assert_includes Payment.completed, payments(:paid_payment)
    assert_not_includes Payment.completed, payments(:open_payment)
  end

  test "pending_or_open scope returns open payments" do
    assert_includes Payment.pending_or_open, payments(:open_payment)
    assert_not_includes Payment.pending_or_open, payments(:paid_payment)
  end

  test "unsuccessful? is true for payments that can never succeed anymore" do
    payment = payments(:open_payment)

    Payment::UNSUCCESSFUL_STATUSES.each do |status|
      payment.update!(status: status)
      assert payment.unsuccessful?, "expected #{status} to be unsuccessful"
    end

    %w[open pending authorized paid].each do |status|
      payment.update!(status: status)
      assert_not payment.unsuccessful?, "expected #{status} not to be unsuccessful"
    end
  end

  test "a refunded payment remains paid and blocks a new payment" do
    payment = payments(:paid_payment)
    payment.update!(amount_refunded_cents: 1_000)

    assert payment.refunded?
    assert payment.paid?
    assert_not payment.unsuccessful?
    assert_includes Payment.refunded, payment
    assert_includes Payment.completed, payment
    assert_includes Payment.blocking, payment
  end

  test "a paid payment cannot change status or accept another attempt on its order" do
    payment = payments(:paid_payment)
    assert_not payment.update(status: "failed")
    assert_equal "paid", payment.reload.status

    payment.update!(amount_refunded_cents: 500)
    attempt = Payment.new(order: payment.order, amount_cents: payment.amount_cents, description: "Another attempt")
    assert_not attempt.save
    assert_includes attempt.errors[:base], "A closed order cannot accept another payment"
  end

  test "unsuccessful and blocking scopes filter on the status" do
    expired = payments(:open_payment)
    expired.update!(status: "expired")

    assert_includes Payment.unsuccessful, expired
    assert_not_includes Payment.unsuccessful, payments(:paid_payment)
    assert_includes Payment.blocking, payments(:paid_payment)
    assert_not_includes Payment.blocking, expired
  end

  test "a terminal unsuccessful Mollie attempt reprices a draft order" do
    participant = participants(:three)
    order = participant.order
    order.update_column(:status, "draft")
    product = order.products.sole
    old_price = product.price_cents
    payment = Payment.create!(participant:, status: "pending", amount_cents: old_price, description: "Attempt")

    travel_to Date.new(2027, 2, 1) do
      payment.update!(status: "expired")
    end

    assert_equal participant.participant_ticket.price_for(date: Date.new(2027, 2, 1)), product.reload.price_cents
    assert_equal old_price, payment.reload.amount_cents
  end

  test "a successful payment leaves the stored product price unchanged" do
    participant = participants(:three)
    product = participant.order.products.sole
    original_price = product.price_cents
    payment = Payment.create!(participant:, status: "pending", amount_cents: original_price, description: "Attempt")

    travel_to Date.new(2027, 2, 1) do
      payment.update!(status: "paid")
    end

    assert_equal original_price, product.reload.price_cents
    assert_equal original_price, payment.reload.amount_cents
  end

  test "sends payment confirmation email when status changes to paid" do
    payment = payments(:open_payment)
    assert_emails 1 do
      payment.update!(status: "paid")
    end
  end

  test "does not send payment confirmation email when status changes to a non-paid status" do
    payment = payments(:open_payment)
    assert_no_emails do
      payment.update!(status: "failed")
    end
  end

  test "does not send payment confirmation email when confirmation_sent is already true" do
    payment = payments(:open_payment)
    payment.update_columns(confirmation_sent: true)
    assert_no_emails do
      payment.update!(status: "paid")
    end
  end

  test "does not resend payment confirmation email when an already paid payment is saved" do
    payment = payments(:paid_payment)
    assert_no_emails do
      payment.update!(status: "paid")
    end
  end

  test "defaults to the mollie provider" do
    payment = Payment.new(participant: participants(:one))
    assert_equal "mollie", payment.provider
    assert_not payment.manual?
  end

  test "validates provider inclusion" do
    payment = Payment.new(
      participant: participants(:one),
      status: "paid",
      amount_cents: 19_000,
      description: "Test",
      provider: "paypal"
    )
    assert_not payment.valid?
    assert payment.errors[:provider].any?
  end

  test "validates payment_method inclusion for manual payments" do
    payment = Payment.new(
      participant: participants(:one),
      status: "paid",
      amount_cents: 19_000,
      description: "Test",
      provider: "manual",
      payment_date: Date.current,
      payment_method: "bitcoin"
    )
    assert_not payment.valid?
    assert payment.errors[:payment_method].any?
  end

  test "allows any payment method reported by mollie" do
    payment = Payment.new(
      participant: participants(:one),
      status: "paid",
      amount_cents: 19_000,
      description: "Test",
      provider: "mollie",
      payment_method: "ideal"
    )
    assert payment.valid?
  end

  test "allows a blank payment method for mollie payments" do
    assert payments(:open_payment).valid?
    assert_nil payments(:open_payment).payment_method
  end

  test "disallows mollie payment id on manual payments" do
    payment = Payment.new(
      participant: participants(:one),
      status: "paid",
      amount_cents: 19_000,
      description: "Test",
      provider: "manual",
      payment_date: Date.current,
      payment_method: "cash",
      mollie_payment_id: "tr_manual"
    )

    assert_not payment.valid?
    assert payment.errors[:mollie_payment_id].any?
  end

  test "manual? is true for payments received outside mollie" do
    assert payments(:manual_payment).manual?
    assert_not payments(:paid_payment).manual?
  end

  test "manual scope returns manually recorded payments" do
    assert_includes Payment.manual, payments(:manual_payment)
    assert_not_includes Payment.manual, payments(:paid_payment)
  end

  test "labels humanize the provider and payment method" do
    assert_equal "Manual", payments(:manual_payment).provider_label
    assert_equal "Bank transfer", payments(:manual_payment).payment_method_label
    assert_nil payments(:open_payment).payment_method_label
    assert_equal "Point of sale", Payment.payment_method_label("pointofsale")
    assert_equal "PayPal", Payment.payment_method_label("paypal")
  end

  test "accepts pointofsale and paypal as manual payment methods" do
    payment = payments(:manual_payment)

    payment.payment_method = "pointofsale"
    assert payment.valid?

    payment.payment_method = "paypal"
    assert payment.valid?
  end

  test "sends payment confirmation email when created as paid" do
    payments(:open_payment).update!(status: "failed")
    assert_emails 1 do
      Payment.create!(
        participant: participants(:one),
        status: "paid",
        amount_cents: participants(:one).order.total_cents,
        description: "Cash at the venue",
        provider: "manual",
        payment_date: Date.current,
        payment_method: "cash"
      )
    end
  end

  test "does not send payment confirmation email when created as open" do
    payments(:open_payment).update!(status: "failed")
    assert_no_emails do
      Payment.create!(
        participant: participants(:one),
        status: "open",
        amount_cents: participants(:one).order.total_cents,
        description: "Bank transfer pending",
        provider: "manual",
        payment_date: Date.current,
        payment_method: "bank_transfer"
      )
    end
  end
  # Mollie integration
  test "build_for builds an unsaved open payment for the current price" do
    participant = participants(:three)

    payment = nil
    travel_to(Time.zone.local(2026, 8, 1)) { payment = Payment.build_for(participant) }

    assert_not payment.persisted?
    assert_equal "open", payment.status
    assert_equal participant, payment.participant
    assert_equal 19_000, payment.amount_cents
    assert_equal "EGC 2027 All events - #{participant.participant_number}", payment.description
  end

  test "build_for_hostel_booking builds an unsaved payment for current hostel prices" do
    booking = travel_to Time.zone.local(2027, 1, 31) do
      users(:one).hostel_bookings.create!(
        arrival_date: Date.new(2027, 7, 24),
        departure_date: Date.new(2027, 7, 26),
        double_rooms: 1
      )
    end

    travel_to Time.zone.local(2027, 3, 1) do
      payment = Payment.build_for_hostel_booking(booking)

      assert_not payment.persisted?
      assert_equal booking, payment.hostel_booking
      assert_nil payment.participant
      assert_equal 2 * 8_200, payment.amount_cents
      assert_equal Date.new(2027, 3, 1), booking.reload.priced_on
      assert_equal booking.description, payment.description
    end
  end

  test "price_valid_until uses the date the payment was created" do
    payment = payments(:open_payment)
    payment.update!(created_at: Time.zone.local(2026, 8, 15))

    travel_to Time.zone.local(2026, 9, 10) do
      assert_equal Date.new(2026, 8, 31), payment.price_valid_until
    end
  end

  test "requires a payment date for manual payments" do
    payment = payments(:manual_payment)
    payment.payment_date = nil

    assert_not payment.valid?
    assert_includes payment.errors[:payment_date], "can't be blank"
  end

  test "does not require a payment date for mollie payments" do
    payment = payments(:open_payment)

    assert_nil payment.payment_date
    assert payment.valid?
  end

  test "sets the payment date of a mollie payment to its creation date when it becomes paid" do
    payment = payments(:open_payment)
    payment.update_columns(created_at: Time.zone.local(2026, 9, 1, 10))

    travel_to Time.zone.local(2026, 9, 5) do
      payment.sync_from_mollie!(OpenStruct.new(status: "paid", attributes: { "method" => "ideal" }))
    end

    assert_equal Date.new(2026, 9, 1), payment.reload.payment_date
  end

  test "sets the payment date of a mollie payment that is charged back without being seen as paid" do
    payment = payments(:open_payment)
    payment.update_columns(created_at: Time.zone.local(2026, 9, 1, 10))

    payment.sync_from_mollie!(OpenStruct.new(status: "paid", amount_charged_back: OpenStruct.new(value: "50.00"), attributes: {}))

    assert_equal "paid", payment.reload.status
    assert_equal 5_000, payment.amount_charged_back_cents
    assert_equal Date.new(2026, 9, 1), payment.payment_date
  end

  test "keeps the payment date of a paid mollie payment that is refunded later" do
    payment = payments(:paid_payment)
    payment.update_columns(payment_date: Date.new(2026, 8, 1))

    payment.sync_from_mollie!(OpenStruct.new(status: "paid", amount_refunded: OpenStruct.new(value: "50.00"), attributes: {}))

    assert_equal "paid", payment.reload.status
    assert_equal 5_000, payment.amount_refunded_cents
    assert_equal Date.new(2026, 8, 1), payment.payment_date
  end

  test "does not set the payment date of a mollie payment that is not paid" do
    payment = payments(:open_payment)

    payment.sync_from_mollie!(OpenStruct.new(status: "expired", attributes: {}))

    assert_nil payment.reload.payment_date
  end

  test "sync_from_mollie! records the status and reported payment method" do
    payment = payments(:open_payment)

    payment.sync_from_mollie!(OpenStruct.new(status: "paid", attributes: { "method" => "ideal" }))

    payment.reload
    assert_equal "paid", payment.status
    assert_equal "ideal", payment.payment_method
  end

  test "sync_from_mollie! keeps the existing payment method when Mollie reports none" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(OpenStruct.new(status: "paid"))

    assert_equal "ideal", payment.reload.payment_method
  end

  test "sync_from_mollie! records a refund while keeping the payment paid" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(
      OpenStruct.new(status: "paid", amount_refunded: OpenStruct.new(value: BigDecimal("10.00"), currency: "EUR"))
    )

    assert_equal "paid", payment.reload.status
    assert_equal 1_000, payment.amount_refunded_cents
  end

  test "a charged-back payment remains paid and blocks a new payment" do
    payment = payments(:paid_payment)
    payment.update!(amount_charged_back_cents: 5_000)

    assert payment.charged_back?
    assert payment.paid?
    assert_not payment.unsuccessful?
    assert_includes Payment.charged_back, payment
    assert_includes Payment.reversed, payment
    assert_includes Payment.completed, payment
    assert_includes Payment.blocking, payment
  end

  test "sync_from_mollie! records a charged-back Mollie payment as charged back" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(
      OpenStruct.new(
        status: "paid",
        amount_refunded: OpenStruct.new(value: BigDecimal("0.00"), currency: "EUR"),
        amount_charged_back: OpenStruct.new(value: BigDecimal("50.00"), currency: "EUR")
      )
    )

    payment.reload
    assert_equal "paid", payment.status
    assert_equal 5_000, payment.amount_charged_back_cents
  end

  test "sync_from_mollie! reads the charged-back amount from a Mollie payment" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(
      Mollie::Payment.new(
        "id" => payment.mollie_payment_id,
        "status" => "paid",
        "amount_charged_back" => { "value" => "50.00", "currency" => "EUR" }
      )
    )

    assert_equal "paid", payment.reload.status
    assert_equal 5_000, payment.amount_charged_back_cents
  end

  test "sync_from_mollie! records both a refund and a chargeback" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(
      OpenStruct.new(
        status: "paid",
        amount_refunded: OpenStruct.new(value: BigDecimal("10.00"), currency: "EUR"),
        amount_charged_back: OpenStruct.new(value: BigDecimal("40.00"), currency: "EUR")
      )
    )

    assert_equal "paid", payment.reload.status
    assert_equal 1_000, payment.amount_refunded_cents
    assert_equal 4_000, payment.amount_charged_back_cents
  end

  test "sync_from_mollie! keeps a payment paid when nothing was charged back" do
    payment = payments(:paid_payment)

    payment.sync_from_mollie!(
      OpenStruct.new(status: "paid", amount_charged_back: OpenStruct.new(value: BigDecimal("0.00"), currency: "EUR"))
    )

    payment.reload
    assert_equal "paid", payment.status
  end

  test "refresh_from_mollie! does nothing without a Mollie payment id" do
    payment = payments(:manual_payment)

    assert_nil payment.refresh_from_mollie!
    assert_equal "paid", payment.reload.status
  end

  test "refresh_from_mollie swallows Mollie errors" do
    payment = payments(:open_payment)

    with_mollie_get(->(_id) { raise Mollie::Exception, "boom" }) do
      assert_nil payment.refresh_from_mollie
    end

    assert_equal "open", payment.reload.status
  end

  test "resume_mollie_checkout! returns the checkout url of an open payment" do
    payment = payments(:open_payment)
    remote = OpenStruct.new(id: payment.mollie_payment_id, status: "open", checkout_url: "https://example.test/checkout")

    with_mollie_get(->(_id) { remote }) do
      assert_equal "https://example.test/checkout", payment.resume_mollie_checkout!
    end

    assert_equal "open", payment.reload.status
  end

  test "resume_mollie_checkout! does not return a checkout url for pending or authorized payments" do
    %w[pending authorized].each do |status|
      payment = payments(:open_payment)
      remote = OpenStruct.new(id: payment.mollie_payment_id, status:, checkout_url: "https://example.test/checkout")

      with_mollie_get(->(_id) { remote }) do
        assert_nil payment.resume_mollie_checkout!
      end

      assert_equal status, payment.reload.status
    end
  end

  test "resume_mollie_checkout! returns nil when the checkout can no longer be completed" do
    payment = payments(:open_payment)
    remote = OpenStruct.new(id: payment.mollie_payment_id, status: "failed", checkout_url: "https://example.test/checkout")

    with_mollie_get(->(_id) { remote }) do
      assert_nil payment.resume_mollie_checkout!
    end

    assert_equal "failed", payment.reload.status
  end

  test "start_mollie_checkout! stores the Mollie id and returns the checkout url" do
    payment = payments(:open_payment)
    payment.update!(mollie_payment_id: nil)
    created_params = nil
    remote = OpenStruct.new(id: "tr_started_123", checkout_url: "https://example.test/new-checkout")

    with_mollie_create(->(params) { created_params = params; remote }) do
      assert_equal "https://example.test/new-checkout",
        payment.start_mollie_checkout!(redirect_url: "https://egc2027.test/return", webhook_url: "https://egc2027.test/hook")
    end

    assert_equal "tr_started_123", payment.reload.mollie_payment_id
    assert_equal payment.description, created_params[:description]
    assert_equal "190.00", created_params[:amount][:value]
    assert_equal "https://egc2027.test/hook", created_params[:webhook_url]
  end

  test "start_mollie_checkout! does not replace an existing Mollie id" do
    payment = payments(:open_payment)
    remote = OpenStruct.new(id: "tr_restarted_123", checkout_url: "https://example.test/restarted-checkout")

    with_mollie_create(->(_params) { remote }) do
      assert_raises(ActiveRecord::RecordNotSaved) { payment.start_mollie_checkout!(redirect_url: "https://egc2027.test/return", webhook_url: "https://egc2027.test/hook") }
    end

    assert_equal "tr_open123", payment.reload.mollie_payment_id
  end

  test "start_mollie_checkout! retains the Mollie id when no checkout url is returned" do
    payment = payments(:open_payment)
    payment.update!(mollie_payment_id: nil)

    with_mollie_create(->(_params) { OpenStruct.new(id: "tr_no_url", checkout_url: nil) }) do
      assert_nil payment.start_mollie_checkout!(redirect_url: "https://egc2027.test/return", webhook_url: "https://egc2027.test/hook")
    end
    assert_equal "tr_no_url", payment.reload.mollie_payment_id
  end

  test "sync_from_mollie_webhook updates the matching payment" do
    payment = payments(:open_payment)
    remote = OpenStruct.new(id: payment.mollie_payment_id, status: "paid")

    with_mollie_get(->(_id) { remote }) do
      assert_equal payment, Payment.sync_from_mollie_webhook(payment.mollie_payment_id)
    end

    assert_equal "paid", payment.reload.status
  end

  test "sync_from_mollie_webhook ignores unknown payments" do
    with_mollie_get(->(id) { OpenStruct.new(id: id, status: "paid") }) do
      assert_nil Payment.sync_from_mollie_webhook("tr_unknown")
    end
  end

  test "webhook recovers an attempt from metadata and finalizes its order" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order = participant.order
    assert order.draft?
    payment = order.payments.create!(amount_cents: order.total_cents, description: "Checkout")
    remote = OpenStruct.new(id: "tr_recovered", status: "paid",
      metadata: { "payment_id" => payment.id, "order_id" => order.id },
      amount: OpenStruct.new(value: format("%.2f", payment.amount_cents / 100.0), currency: "EUR"))

    with_mollie_get(->(_id) { remote }) do
      assert_equal payment, Payment.sync_from_mollie_webhook(remote.id)
    end

    assert_equal remote.id, payment.reload.mollie_payment_id
    assert payment.paid?
    assert_not payment.reconciliation_required?
    assert order.reload.submitted?
  end

  test "webhook ignores metadata with a mismatched order" do
    payment = payments(:open_payment)
    payment.update!(mollie_payment_id: nil)
    remote = OpenStruct.new(id: "tr_wrong_order", status: "paid",
      metadata: { payment_id: payment.id, order_id: orders(:two).id })

    with_mollie_get(->(_id) { remote }) do
      assert_nil Payment.sync_from_mollie_webhook(remote.id)
    end

    assert_nil payment.reload.mollie_payment_id
    assert_equal "open", payment.status
  end

  test "webhook metadata cannot replace an existing Mollie id" do
    payment = payments(:open_payment)
    original_id = payment.mollie_payment_id
    remote = OpenStruct.new(id: "tr_different", status: "paid",
      metadata: { payment_id: payment.id, order_id: payment.order_id })

    with_mollie_get(->(_id) { remote }) do
      assert_nil Payment.sync_from_mollie_webhook(remote.id)
    end

    assert_equal original_id, payment.reload.mollie_payment_id
    assert_equal "open", payment.status
  end

  test "simulate_mollie_status! records the simulated status without a Mollie id" do
    payment = payments(:open_payment)

    payment.simulate_mollie_status!("failed")

    payment.reload
    assert_equal "failed", payment.status
    assert_nil payment.mollie_payment_id
  end

  private

  def with_mollie_get(stub)
    original = Mollie::Payment.method(:get)
    Mollie::Payment.define_singleton_method(:get) { |id| stub.call(id) }
    yield
  ensure
    Mollie::Payment.define_singleton_method(:get, &original)
  end

  def with_mollie_create(stub)
    original = Mollie::Payment.method(:create)
    Mollie::Payment.define_singleton_method(:create) { |**params| stub.call(params) }
    yield
  ensure
    Mollie::Payment.define_singleton_method(:create, &original)
  end
  test "preloaded participant and hostel payment payees need no extra queries" do
    participant = participants(:two)
    booking = users(:one).hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
    booking.order.update_column(:status, "submitted")
    hostel_payment = Payment.build_for_hostel_booking(booking)
    hostel_payment.save!
    participant_payment = payments(:paid_payment)
    loaded = Payment.includes(:participants, :hostel_bookings).where(id: [participant_payment.id, hostel_payment.id]).index_by(&:id)

    assert_no_queries do
      assert_equal participant, loaded.fetch(participant_payment.id).participant
      assert_nil loaded.fetch(participant_payment.id).hostel_booking
      assert_equal booking, loaded.fetch(hostel_payment.id).hostel_booking
      assert_nil loaded.fetch(hostel_payment.id).participant
    end
  end
end
