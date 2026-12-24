class PaymentOrderSnapshot
  def self.capture(order)
    products = order.products.includes(:productable).order(:id).to_a
    tickets = products.filter_map { |product| product.productable if product.productable.is_a?(ParticipantTicket) }
    ActiveRecord::Associations::Preloader.new(records: tickets, associations: :participant).call

    {
      "currency" => "EUR",
      "products" => products.map do |product|
        item = product.productable
        details = case item
        when ParticipantTicket
          { "participant_id" => item.participant_id,
            "attendance" => item.participant.attributes.slice("first_week", "second_week", "weekend", "age_group") }
        when HostelBooking
          item.attributes.slice("arrival_date", "departure_date", "single_rooms", "double_rooms",
            "six_person_rooms", "mixed_dorm_beds", "female_dorm_beds", "breakfasts", "priced_on",
            "single_room_price_cents", "double_room_price_cents", "six_person_room_price_cents",
            "mixed_dorm_bed_price_cents", "female_dorm_bed_price_cents", "breakfast_price_cents")
        when Donation
          { "participant_id" => item.participant_id }
        when FriendMembership
          item.attributes.slice("participant_id", "tier", "benefits_version")
        else
          raise ArgumentError, "Unsupported product type: #{product.productable_type}"
        end
        { "id" => product.id, "type" => product.productable_type, "item_id" => product.productable_id,
          "price_cents" => product.price_cents, "details" => details }
      end
    }.as_json
  end
end
