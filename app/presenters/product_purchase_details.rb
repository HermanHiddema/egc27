class ProductPurchaseDetails
  attr_reader :adjustments

  def initialize(product:, payment:)
    @product = product
    @payment = payment
    @adjustments = product&.applied_adjustments || []
  end

  def original_properties
    return {} unless @product

    initial = @product.product_adjustments.find(&:initial_state?)&.new_state
    properties = initial["product_properties"] || initial["original_state"] if initial.is_a?(Hash)
    return properties if properties.is_a?(Hash) && properties.present?

    details = payment_snapshot_details
    return {} unless details
    return details unless @product.productable_type == "ParticipantTicket"

    attendance = details["attendance"]
    return {} unless attendance.is_a?(Hash)

    option = ProductInitialSnapshot::ATTENDANCE_OPTIONS[attendance.values_at("first_week", "weekend", "second_week")]
    { "attendance_option" => option, "age_group" => attendance["age_group"] }.compact
  end

  private

  def payment_snapshot_details
    return unless @payment&.paid?

    snapshot = @payment.order_snapshot
    products = snapshot["products"] if snapshot.is_a?(Hash)
    return unless products.is_a?(Array)

    line = products.find do |entry|
      entry.is_a?(Hash) && entry.values_at("id", "type", "item_id") == [@product.id, @product.productable_type, @product.productable_id]
    end
    details = line&.fetch("details", nil)
    details if details.is_a?(Hash)
  end
end
