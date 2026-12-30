module Admin::ProductAdjustmentsHelper
  def admin_product_adjustment_navigation(product, origin:)
    if origin == "product" && product.productable.is_a?(HostelBooking)
      params.permit(:sort, :direction, :order_status, :booking_status, :page, payment_status: []).to_h.symbolize_keys.merge(origin:)
    else
      admin_orders_overview_params.merge(origin:, return_order_id: params[:return_order_id].to_s[/\A\d+\z/]).compact
    end
  end

  def admin_product_adjustment_return_path(product)
    origin = params[:origin]
    navigation = admin_product_adjustment_navigation(product, origin:).except(:origin)
    return polymorphic_path([:admin, product.productable], **navigation) if origin == "product"

    admin_order_path(product.order, **navigation, anchor: "product-#{product.id}")
  end

  def adjustment_product_label(product)
    "#{product.productable.class.display_name.humanize} ##{product.productable_id}"
  end

  def adjustment_attendance_label(option)
    CongressPassPricing.new(attendance_option: option).attendance_label
  end

  def adjustment_pricing_basis_label(basis)
    if basis["period"]
      { "special" => "Special", "early" => "Early Bird", "regular" => "Regular", "late" => "Late Bird" }
        .fetch(basis["period"], basis["period"].humanize)
    elsif basis["priced_on"]
      "Hostel rates from #{Date.iso8601(basis.fetch('priced_on')).strftime('%d/%m/%Y')}"
    else
      "Fixed paid amount"
    end
  rescue Date::Error
    "Saved hostel rates"
  end

  def adjustment_entitlement_summary(product, properties)
    case product.productable
    when ParticipantTicket
      "#{adjustment_attendance_label(properties['attendance_option'])} · age #{properties['age_group']}"
    when HostelBooking
      dates = %w[arrival_date departure_date].map { |key| Date.iso8601(properties.fetch(key)).strftime("%d/%m/%Y") }.join(" – ")
      rooms = HostelBooking::ROOM_TYPES.filter_map do |room|
        "#{properties[room]} × #{HostelPricing::ROOM_TYPES.fetch(room).fetch(:short_label)}" if properties[room].to_i.positive?
      end
      [dates, *rooms, "#{pluralize(properties['breakfasts'], 'breakfast')} per night"].join(" · ")
    when Donation
      "Donation · Sponsor list #{properties['show_in_sponsor_list'] ? 'Yes' : 'No'}"
    when FriendMembership
      "#{properties['tier'].to_s.capitalize} membership · Sponsor list #{properties['show_in_sponsor_list'] ? 'Yes' : 'No'} · Conference badges #{properties['show_badge'] ? 'Yes' : 'No'}"
    end
  rescue Date::Error, KeyError
    "Historical entitlement details unavailable"
  end

  def product_adjustment_effect(product, type)
    case product.productable
    when ParticipantTicket
      type == "cancellation" ? "The ticket will become invalid immediately." : "The ticket will remain valid for the reduced attendance period."
    when HostelBooking
      type == "cancellation" ? "The accommodation will be canceled immediately." : "The reduced accommodation will take effect immediately."
    when Donation
      "The donation will stop qualifying for paid-donor recognition immediately."
    when FriendMembership
      "The membership benefits and recognition will end immediately."
    end
  end
end
