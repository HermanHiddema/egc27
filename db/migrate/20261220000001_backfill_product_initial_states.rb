# This migration deliberately contains its own historical pricing and audit
# readers. Never replace them with application models or current price tables.
class BackfillProductInitialStates < ActiveRecord::Migration[8.1]
  class Product < ActiveRecord::Base; self.table_name = "products"; end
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
    Product.where(order_id: Payment.where(status: "paid").select(:order_id)).find_each do |product|
      next if Adjustment.exists?(product_id: product.id, sequence: 0, adjustment_type: "initial_state")

      begin
        payments = Payment.where(order_id: product.order_id, status: "paid").order(:created_at, :id).to_a
        raise "multiple successful payments" unless payments.one?
        payment = payments.first
        snapshot = snapshot_for(product, payment)
        Adjustment.create!(product_id: product.id, sequence: 0, adjustment_type: "initial_state", status: "applied",
          new_state: snapshot, currency: "EUR", additional_charge_cents: 0, refund_cents: 0)
      rescue ActiveRecord::RecordNotFound, ArgumentError, KeyError, TypeError, NoMethodError, Psych::Exception, RuntimeError => e
        problems << "Product #{product.id}: #{e.message}"
      end
    end
    raise "Cannot backfill initial product states:\n#{problems.join("\n")}" if problems.any?
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Product adjustment history cannot be deleted" if Adjustment.exists?
  end

  private

  def snapshot_for(product, payment)
    at = payment.created_at
    order_snapshot = payment.order_snapshot
    lines = order_snapshot.is_a?(Hash) ? order_snapshot["products"] : nil
    if lines
      raise "payment currency is not EUR" unless order_snapshot["currency"] == "EUR"
      raise "payment lines do not add up to paid amount" unless lines.sum { |line| Integer(line.fetch("price_cents")) } == payment.amount_cents
      line = lines.find { |entry| entry["id"] == product.id }
      raise "product missing from payment snapshot" unless line
      raise "payment snapshot product identity differs" unless line["type"] == product.productable_type && line["item_id"] == product.productable_id
      price = Integer(line.fetch("price_cents"))
      details = line.fetch("details")
    else
      historical_product = state_at(product, "Product", at)
      price = historical_product.fetch("price_cents")
      # An amount can be attributed without a line snapshot only for a
      # single-product order and only when it matches the successful payment.
      raise "missing product-level payment amounts" unless Product.where(order_id: product.order_id).count == 1 && price == payment.amount_cents
      details = nil
    end
    raise "invalid original price" unless price.is_a?(Integer) && price.positive?

    state, basis = original_state(product, details, price, at)
    paid_attributes = paid_payment_state(payment)
    raise "successful payment date is missing" if paid_attributes["payment_date"].blank?
    { "product_id" => product.id, "product_type" => product.productable_type, "productable_id" => product.productable_id,
      "order_id" => product.order_id, "price_cents" => price, "currency" => "EUR", "original_state" => state,
      "pricing_basis" => basis, "payment" => { "id" => payment.id, "provider" => paid_attributes["provider"],
        "reference" => paid_attributes["reference"], "mollie_payment_id" => paid_attributes["mollie_payment_id"],
        "date" => paid_attributes.fetch("payment_date")&.to_date&.iso8601 }, "snapshot_created_at" => Time.current.iso8601(6) }
  end

  def original_state(product, details, price, at)
    case product.productable_type
    when "ParticipantTicket"
      participant_id = if details
        details.fetch("participant_id")
      else
        state_at(Ticket.find(product.productable_id), "ParticipantTicket", at).fetch("participant_id")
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
      later ? load_yaml(later.object) : payment.attributes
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
