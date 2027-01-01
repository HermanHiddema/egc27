module Admin::ProductAdjustmentsHelper
  def admin_product_adjustment_navigation(product, origin:)
    return admin_order_product_detail_params.merge(origin:) if params[:from_order] == "1"

    if origin == "product" && product.productable.is_a?(HostelBooking)
      return params.permit(:sort, :direction, :order_status, :booking_status, :page, payment_status: []).to_h.symbolize_keys.merge(origin:)
    end

    admin_order_navigation_params.merge(origin:).compact
  end

  def admin_product_adjustment_return_path(product)
    origin = params[:origin]
    if origin == "product"
      navigation = admin_product_adjustment_navigation(product, origin:).except(:origin)
      return polymorphic_path([:admin, product.productable], **navigation)
    end

    admin_order_product_return_path(product)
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
    adjustment_entitlement_lines(product, properties).join(" · ")
  end

  def adjustment_entitlement_lines(product, properties)
    case product.productable
    when ParticipantTicket
      ["#{adjustment_attendance_label(properties['attendance_option'])} · age #{properties['age_group']}"]
    when HostelBooking
      arrival, departure = %w[arrival_date departure_date].map { |key| Date.iso8601(properties.fetch(key)) }
      stay = "#{eu_date_range(arrival, departure)} (#{pluralize((departure - arrival).to_i, 'night')})"
      rooms = HostelBooking::ROOM_TYPES.filter_map do |room|
        "#{properties[room]} × #{HostelPricing::ROOM_TYPES.fetch(room).fetch(:short_label)}" if properties[room].to_i.positive?
      end
      [stay, [*rooms, "#{pluralize(properties['breakfasts'], 'breakfast')} per night"].join(" · ")]
    when Donation
      ["Donation · Sponsor list #{properties['show_in_sponsor_list'] ? 'Yes' : 'No'}"]
    when FriendMembership
      ["#{properties['tier'].to_s.capitalize} membership · Sponsor list #{properties['show_in_sponsor_list'] ? 'Yes' : 'No'} · Conference badges #{properties['show_badge'] ? 'Yes' : 'No'}"]
    else
      []
    end
  rescue Date::Error, KeyError
    ["Historical entitlement details unavailable"]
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
