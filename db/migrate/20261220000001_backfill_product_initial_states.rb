# This migration deliberately contains its own historical pricing and audit
# readers. Never replace them with application models or current price tables.
class BackfillProductInitialStates < ActiveRecord::Migration[8.1]
  class Product < ActiveRecord::Base; self.table_name = "products"; end
  class Order < ActiveRecord::Base; self.table_name = "orders"; end
  class Payment < ActiveRecord::Base; self.table_name = "payments"; end
  class Adjustment < ActiveRecord::Base; self.table_name = "product_adjustments"; end
  class Version < ActiveRecord::Base; self.table_name = "versions"; end
  class Ticket < ActiveRecord::Base; self.table_name = "participant_tickets"; end
  class Participant < ActiveRecord::Base; self.table_name = "participants"; end
  class Booking < ActiveRecord::Base; self.table_name = "hostel_bookings"; end
  class Donation < ActiveRecord::Base; self.table_name = "donations"; end
  class Membership < ActiveRecord::Base; self.table_name = "friend_memberships"; end

  TICKET_PRICES = {
    "all_events" => [190, 220, 260, 300], "first_week_plus_weekend" => [130, 160, 190, 230],
    "weekend_only" => [50, 60, 70, 80], "weekend_plus_second_week" => [130, 160, 190, 230]
  }.freeze
  TIERS = %w[special early regular late].freeze
  AGE_NUMERATORS = { "0-11" => 20, "12-17" => 50, "18-49" => 100, "50+" => 100 }.freeze
  OPTIONS = {
    [true, true, true] => "all_events", [true, true, false] => "first_week_plus_weekend",
    [false, true, false] => "weekend_only", [false, true, true] => "weekend_plus_second_week"
  }.freeze
  ROOM_COLUMNS = {
    "single_rooms" => "single_room_price_cents", "double_rooms" => "double_room_price_cents",
    "six_person_rooms" => "six_person_room_price_cents", "mixed_dorm_beds" => "mixed_dorm_bed_price_cents",
    "female_dorm_beds" => "female_dorm_bed_price_cents"
  }.freeze

  def up
    # The deploy must also pause payment writes until the new release is active.
    execute "LOCK TABLE payments, products, participant_tickets, participants, hostel_bookings, donations, friend_memberships IN SHARE ROW EXCLUSIVE MODE"
    problems = []
    Order.where(id: Payment.where(status: "paid").select(:order_id)).find_each do |order|
      products = Product.where(order_id: order.id).order(:id).to_a
      existing_ids = Adjustment.where(product_id: products.map(&:id), sequence: 0, adjustment_type: "initial_state").pluck(:product_id).to_set
      legacy_prices = nil
      payments = Payment.where(order_id: order.id, status: "paid").to_a

      products.each do |product|
        next if existing_ids.include?(product.id)

        begin
          raise "multiple successful payments" unless payments.one?
          payment = payments.first
          lines = payment.order_snapshot&.fetch("products", nil)
          legacy_prices ||= reconciled_product_prices(products, payment) unless lines
          snapshot = snapshot_for(product, payment, lines, legacy_prices)
          Adjustment.create!(product_id: product.id, sequence: 0, adjustment_type: "initial_state", status: "applied",
            new_state: snapshot, currency: "EUR", additional_charge_cents: 0, refund_cents: 0)
        rescue ActiveRecord::RecordNotFound, ArgumentError, KeyError, TypeError, NoMethodError, Psych::Exception, RuntimeError => e
          problems << "Product #{product.id}: #{e.message}"
        end
      end
    end
    raise "Cannot backfill initial product states:\n#{problems.join("\n")}" if problems.any?
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Product adjustment history cannot be deleted" if Adjustment.exists?
  end

  private

  def reconciled_product_prices(products, payment)
    prices = products.to_h do |product|
      historical = state_at(product, "Product", payment.created_at)
      unless historical.values_at("order_id", "productable_type", "productable_id") ==
          [product.order_id, product.productable_type, product.productable_id]
        raise "Product #{product.id} identity differs from its purchase history"
      end

      price = historical.fetch("price_cents")
      raise "Product #{product.id} has an invalid historical price" unless price.is_a?(Integer) && price.positive?

      [product.id, price]
    end
    raise "historical product prices do not add up to paid amount" unless prices.values.sum == payment.amount_cents

    prices
  end

  def snapshot_for(product, payment, lines, legacy_prices)
    at = payment.created_at
    if lines
      raise "payment currency is not EUR" unless payment.order_snapshot["currency"] == "EUR"
      raise "payment lines do not add up to paid amount" unless lines.sum { |line| Integer(line.fetch("price_cents")) } == payment.amount_cents
      line = lines.find { |entry| entry["id"] == product.id }
      raise "product missing from payment snapshot" unless line
      raise "payment snapshot product identity differs" unless line["type"] == product.productable_type && line["item_id"] == product.productable_id
      price = Integer(line.fetch("price_cents"))
      details = line.fetch("details")
    else
      price = legacy_prices.fetch(product.id)
      details = nil
    end
    raise "invalid original price" unless price.is_a?(Integer) && price.positive?

    properties, basis = original_properties(product, details, price, at)
    paid_attributes = paid_payment_state(payment)
    raise "successful payment date is missing" if paid_attributes["payment_date"].blank?
    { "product_type" => product.productable_type, "productable_id" => product.productable_id,
      "price_cents" => price, "currency" => "EUR", "product_properties" => properties,
      "pricing_basis" => basis, "payment" => { "id" => payment.id, "provider" => paid_attributes["provider"],
        "reference" => paid_attributes["reference"], "mollie_payment_id" => paid_attributes["mollie_payment_id"],
        "date" => paid_attributes.fetch("payment_date")&.to_date&.iso8601 }, "snapshot_created_at" => Time.current.iso8601(6) }
  end

  def original_properties(product, details, price, at)
    case product.productable_type
    when "ParticipantTicket"
      participant_id = if details
        details.fetch("participant_id")
      else
        ticket = Ticket.find(product.productable_id)
        raise "ParticipantTicket created after payment" if ticket.created_at > at

        # A ticket belongs to the same participant for its lifetime. The legacy
        # migration copied the participant's timestamps onto the ticket, so its
        # updated_at cannot establish when attendance or age changed.
        ticket.participant_id
      end
      attendance = details ? details.fetch("attendance") : state_at(Participant.find(participant_id), "Participant", at)
      option = OPTIONS.fetch(attendance.values_at("first_week", "weekend", "second_week"))
      age = attendance.fetch("age_group")
      numerator = AGE_NUMERATORS.fetch(age)
      matches = TIERS.each_index.select { |index| ((TICKET_PRICES.fetch(option).fetch(index) * numerator + 50) / 100) * 100 == price }
      raise "ticket original rate cannot be uniquely established" unless matches.one?
      index = matches.first
      rates = TICKET_PRICES.transform_values { |prices| ((prices.fetch(index) * numerator + 50) / 100) * 100 }
      [{ "participant_id" => participant_id, "attendance_option" => option, "age_group" => age },
       { "version" => "egc2027-v1", "period" => TIERS.fetch(index), "ticket_prices_cents" => rates }]
    when "HostelBooking"
      booking = state_at(Booking.find(product.productable_id), "HostelBooking", at)
      data = details || booking
      state = data.slice("arrival_date", "departure_date", *ROOM_COLUMNS.keys, "breakfasts").merge("user_id" => booking.fetch("user_id"))
      rates = ROOM_COLUMNS.transform_values { |column| data.fetch(column) }
      breakfast = data.fetch("breakfast_price_cents")
      nights = (Date.parse(state.fetch("departure_date").to_s) - Date.parse(state.fetch("arrival_date").to_s)).to_i
      raise "invalid historical hostel dates" unless nights.positive?
      amount = nights * (ROOM_COLUMNS.keys.sum { |key| Integer(state.fetch(key)) * Integer(rates.fetch(key)) } + Integer(state.fetch("breakfasts")) * Integer(breakfast))
      raise "hostel rates do not match paid product price" unless amount == price
      [state, { "version" => "stored-hostel-rates", "priced_on" => data.fetch("priced_on"),
        "room_prices_cents" => rates, "breakfast_price_cents" => breakfast }]
    when "Donation"
      donation = state_at(Donation.find(product.productable_id), "Donation", at)
      raise "donation participant differs" if details && details.fetch("participant_id") != donation.fetch("participant_id")
      [donation.slice("participant_id", "show_in_sponsor_list"), { "method" => "fixed_paid_amount" }]
    when "FriendMembership"
      membership = state_at(Membership.find(product.productable_id), "FriendMembership", at)
      if details && details.slice("participant_id", "tier", "benefits_version") != membership.slice("participant_id", "tier", "benefits_version")
        raise "membership details differ from payment snapshot"
      end
      [membership.slice("participant_id", "tier", "benefits_version", "show_in_sponsor_list", "show_badge"),
       { "method" => "fixed_paid_amount" }]
    else
      raise "unsupported product type #{product.productable_type}"
    end
  end

  # PaperTrail stores the state immediately before an update in object.
  def state_at(record, type, at)
    raise "#{type} created after payment" if record.created_at > at
    return record.attributes if record.updated_at <= at

    version = Version.where(item_type: type, item_id: record.id).where("created_at > ?", at).where.not(object: nil).order(:created_at, :id).first
    raise "#{type} changed after payment without trustworthy audit history" unless version

    load_yaml(version.object)
  end

  def paid_payment_state(payment)
    versions = Version.where(item_type: "Payment", item_id: payment.id).order(:created_at, :id).to_a
    paid = versions.find do |version|
      changes = version.object_changes.present? ? load_yaml(version.object_changes) : {}
      changes["status"].is_a?(Array) && changes["status"].last == "paid"
    end
    if paid
      later = versions.find { |version| ([version.created_at, version.id] <=> [paid.created_at, paid.id]) == 1 && version.object.present? }
      return payment.attributes unless later

      attributes = load_yaml(later.object)
      # Versions written before AddPaymentDateToPayments omit the key. Use
      # the same backfill rule as that migration for these older audit objects.
      attributes["payment_date"] = payment.created_at.utc.to_date unless attributes.key?("payment_date")
      attributes
    elsif payment.updated_at <= payment.created_at
      payment.attributes
    else
      raise "successful payment details cannot be established from audit history"
    end
  end

  def load_yaml(value)
    return value if value.is_a?(Hash)
    YAML.safe_load(value, permitted_classes: [Date, Time, Symbol, ActiveSupport::TimeWithZone, ActiveSupport::TimeZone], aliases: true)
  end
end
