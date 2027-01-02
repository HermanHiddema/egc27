module Admin::OrdersHelper
  def admin_order_history_event(version, from_order: false)
    case version.item_type
    when "Order"
      changes = version.object_changes.present? ? (PaperTrail.serializer.load(version.object_changes) || {}) : {}
      return "Order created" if version.event == "create"
      return "Draft Order deleted" if version.event == "destroy"
      return "Order canceled" if changes.dig("cancelled_at")&.last.present?
      return "Order submitted" if changes.dig("status")&.last == "submitted"
      return "Order owner changed" if changes.key?("user_id")

      "Order updated"
    when "Product"
      type, id = @history_product_references[version.id]
      label = type.present? && id.present? ? "#{type} ##{id}" : "Product ##{version.item_id}"
      item = @history_product_items[[type, id]]
      navigation = from_order && item&.product&.order_id == @order.id ? admin_order_product_detail_params : {}
      path = case item
      when ParticipantTicket then admin_participant_ticket_path(item, **navigation)
      when HostelBooking then admin_hostel_booking_path(item, **navigation) if item.product
      when FriendMembership then admin_friend_membership_path(item, **navigation) if item.product
      when Donation then admin_donation_path(item, **navigation) if item.product
      end
      action = case version.event
      when "create" then "added"
      when "destroy" then "removed"
      when "item_updated" then "details updated"
      else "updated"
      end
      safe_join([path ? link_to(label, path, class: "text-brand-blue-700 underline") : label, " #{action}"])
    when "Payment"
      payment = @history_payments[version.item_id]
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

  def admin_order_navigation_params
    admin_orders_overview_params.merge(return_order_id: params[:return_order_id].to_s[/\A\d+\z/]).compact
  end

  def admin_order_product_detail_params
    admin_order_navigation_params.merge(from_order: "1")
  end

  def admin_order_product_return_path(product)
    admin_order_path(product.order, **admin_order_navigation_params, anchor: "product-#{product.id}")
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
