module Admin::OrdersHelper
  def admin_order_history_event(version)
    changes = version.changeset || {}
    case version.item_type
    when "Order"
      return "Order created" if version.event == "create"
      return "Draft Order deleted" if version.event == "destroy"
      return "Order canceled" if changes.dig("cancelled_at")&.last.present?
      return "Order submitted" if changes.dig("status")&.last == "submitted"
      return "Order owner changed" if changes.key?("user_id")

      "Order updated"
    when "Product"
      product = Product.find_by(id: version.item_id) || version.reify
      changes = version.changeset || {}
      type = product&.productable_type || changes.dig("productable_type", 1)
      id = product&.productable_id || changes.dig("productable_id", 1)
      label = type.present? && id.present? ? "#{type} ##{id}" : "Product ##{version.item_id}"
      item = case type
      when "ParticipantTicket" then ParticipantTicket.find_by(id: id)
      when "HostelBooking" then HostelBooking.find_by(id: id)
      when "FriendMembership" then FriendMembership.find_by(id: id)
      when "Donation" then Donation.find_by(id: id)
      end
      path = case item
      when ParticipantTicket then admin_participant_ticket_path(item)
      when HostelBooking then admin_hostel_booking_path(item) if item.product
      when FriendMembership then admin_friend_membership_path(item) if item.product
      when Donation then admin_donation_path(item) if item.product
      end
      action = case version.event
      when "create" then "added"
      when "destroy" then "removed"
      when "item_updated" then "details updated"
      else "updated"
      end
      safe_join([path ? link_to(label, path, class: "text-brand-blue-700 underline") : label, " #{action}"])
    when "Payment"
      payment = Payment.find_by(id: version.item_id)
      label = "Payment ##{version.item_id}"
      action = version.event == "create" ? "recorded" : "updated"
      safe_join([payment ? link_to(label, admin_payment_path(payment), class: "text-brand-blue-700 underline") : label, " #{action}"])
    else
      "#{version.item_type} ##{version.item_id} #{version.event}"
    end
  end

  def admin_orders_overview_params
    overview = {}
    overview[:sort] = params[:sort] if Admin::OrdersController::SORT_COLUMNS.include?(params[:sort])
    overview[:direction] = params[:direction] if %w[asc desc].include?(params[:direction])
    statuses = params[:status].is_a?(Array) ? params[:status] : [params[:status]]
    statuses = statuses.select { |status| Admin::OrdersController::STATUS_FILTERS.include?(status) }.uniq
    overview[:status] = statuses if statuses.any?
    overview
  end

  def admin_order_cancellation_message(order)
    counts = order.products.to_a.group_by(&:productable_type).transform_values(&:size)
    items = []
    items << pluralize(counts["ParticipantTicket"], "Participant ticket") if counts["ParticipantTicket"].to_i.positive?
    items << pluralize(counts["HostelBooking"], "Hostel booking") if counts["HostelBooking"].to_i.positive?
    contents = items.any? ? " containing #{items.to_sentence}" : ""

    "Cancel Order #{order.id}#{contents}? Participant registrations will be kept."
  end

  def admin_order_product_summaries(order)
    order.products_for_display.group_by(&:productable_type).flat_map do |type, products|
      if products.many?
        label = { "ParticipantTicket" => "participant ticket", "HostelBooking" => "hostel booking", "Donation" => "donation", "FriendMembership" => "Friends membership" }.fetch(type, "product")
        [pluralize(products.size, label)]
      else
        item = products.first.productable
        [case item
         when ParticipantTicket then "Ticket: #{item.participant.first_name} #{item.participant.last_name}"
         when FriendMembership then "#{item.tier.capitalize} membership"
         when Donation then "Donation"
         else item.description
         end]
      end
    end
  end

  def admin_order_product_label(product)
    item = product.productable
    if item.is_a?(ParticipantTicket)
      "Participant ticket: #{item.participant.first_name} #{item.participant.last_name}"
    else
      item.description
    end
  end
end
