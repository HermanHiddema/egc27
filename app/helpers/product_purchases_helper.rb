module ProductPurchasesHelper
  def product_adjustment_item_label(product)
    { "HostelBooking" => "Booking", "ParticipantTicket" => "Ticket" }.fetch(product.productable_type, "Item")
  end

  def purchase_attendance_label(option)
    CongressPassPricing.new(attendance_option: option).attendance_label
  end

  def purchase_date(value)
    value.is_a?(Date) ? value : Date.iso8601(value.to_s)
  rescue Date::Error
    nil
  end

  def purchase_date_label(value)
    purchase_date(value)&.strftime("%d/%m/%Y")
  end

  def product_change_descriptions(product, adjustment)
    previous = adjustment.previous_state.fetch("product_properties", {})
    updated = adjustment.new_state.fetch("product_properties", {})
    return hostel_change_descriptions(previous, updated) if product.productable_type == "HostelBooking"

    before = purchase_attendance_label(previous["attendance_option"])
    after = purchase_attendance_label(updated["attendance_option"])
    return [] unless before && after && before != after

    ["#{before} → #{after}"]
  end

  private

  def hostel_change_descriptions(previous, updated)
    dates = %w[arrival_date departure_date].filter_map do |field|
      before = purchase_date_label(previous[field])
      after = purchase_date_label(updated[field])
      "#{field.humanize}: #{before} → #{after}" if before && after && before != after
    end
    rooms = HostelPricing::ROOM_TYPES.filter_map do |field, room|
      before = previous[field]
      after = updated[field]
      name = room.fetch(:short_label)
      "#{before} × #{name} → #{after} × #{name}" if before && after && before != after
    end
    before_breakfasts = previous["breakfasts"]
    after_breakfasts = updated["breakfasts"]
    if before_breakfasts && after_breakfasts && before_breakfasts != after_breakfasts
      rooms << "#{pluralize(before_breakfasts, 'breakfast')} → #{pluralize(after_breakfasts, 'breakfast')} per night"
    end
    dates + rooms
  end
end
