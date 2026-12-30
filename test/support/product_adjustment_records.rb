module ProductAdjustmentRecords
  def capture_initial_state(product)
    payment = product.order.payments.completed.sole
    snapshot = ProductInitialSnapshot.capture(order: product.order, order_snapshot: PaymentOrderSnapshot.capture(product.order))
      .fetch(product.id.to_s)
      .merge("payment" => { "id" => payment.id }, "snapshot_created_at" => Time.current.iso8601)
    product.product_adjustments.create!(adjustment_type: "initial_state", sequence: 0, status: "applied", new_state: snapshot)
  end

  def pay_adjustment_order(order)
    OrderRepricingService.call(order:, date: Date.current)
    order.payments.create!(status: "paid", provider: "manual", payment_method: "bank_transfer",
      description: "Products for EGC 2027", payment_date: Date.current, amount_cents: order.total_cents)
  end

  def with_friends_enabled
    previous = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    yield
  ensure
    ENV["FRIENDS_ENABLED"] = previous
  end
end
