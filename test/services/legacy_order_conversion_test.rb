require "test_helper"
require "stringio"

class LegacyOrderConversionTest < ActiveSupport::TestCase
  setup do
    @order = orders(:three)
    @product = @order.products.sole
    @ticket = @product.productable
    @participant = @ticket.participant
    @date = Time.utc(2026, 1, 1)
    [@order, @product, @ticket, @participant].each { |record| record.update_columns(created_at: @date) }
  end

  test "dry run leaves records unchanged and apply is idempotent" do
    output = StringIO.new
    LegacyOrderConversion.new(output: output).call
    assert_equal "submitted", @order.reload.status
    assert_includes output.string, "User #{@order.user_id}: convert Order #{@order.id} to draft; merge source Orders: none; legacy products: 1"

    LegacyOrderConversion.new(apply: true, output: StringIO.new).call
    assert_equal "draft", @order.reload.status
    assert_equal @ticket.id, @product.reload.productable_id
    assert_no_difference ["Order.count", "Product.count", "ParticipantTicket.count"] do
      LegacyOrderConversion.new(apply: true, output: StringIO.new).call
    end
  end

  test "reuses an existing draft and preserves its products" do
    draft = @order.user.orders.create!(status: "draft")
    booking = @order.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
    booking_product = booking.product
    output = StringIO.new
    LegacyOrderConversion.new(apply: true, output: output).call
    assert_includes output.string, "User #{@order.user_id}: reuse draft Order #{draft.id}; merge source Orders: #{@order.id}; legacy products: 1"
    assert_equal draft.id, @product.reload.order_id
    assert_equal draft.id, booking_product.reload.order_id
    assert_equal 2, draft.products.count
    assert_not Order.exists?(@order.id)
  end

  test "legacy hostel booking orders remain submitted without payment history" do
    booking = @order.user.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 27), double_rooms: 1)
    booking_order = booking.order
    booking_product = booking.product
    booking_order.update_column(:status, "submitted")
    [booking, booking_order, booking_product].each { |record| record.update_columns(created_at: @date) }
    PaperTrail::Version.where(item_type: "HostelBooking", item_id: booking.id).delete_all
    PaperTrail::Version.where(item_type: "Order", item_id: booking_order.id).delete_all
    PaperTrail::Version.where(item_type: "Product", item_id: booking_product.id).delete_all
    PaperTrail::Version.where(order_id: booking_order.id).delete_all
    original_order = booking_order.reload.attributes
    original_product = booking_product.reload.attributes
    original_booking = booking.reload.attributes
    output = StringIO.new

    LegacyOrderConversion.new(apply: true, output: output).call

    assert_includes output.string, "Skip order #{booking_order.id}: legacy hostel bookings were submitted with commitment to pay"
    assert_equal original_order, booking_order.reload.attributes
    assert_equal original_product, booking_product.reload.attributes
    assert_equal original_booking, booking.reload.attributes
    assert_equal "draft", @order.reload.status
  end

  test "payment history excludes orders" do
    Payment.create!(order: @order, amount_cents: @product.price_cents, description: "test", status: "failed")
    output = StringIO.new
    LegacyOrderConversion.new(apply: true, output: output).call
    assert_match(/payment history/, output.string)
    assert_equal "submitted", @order.reload.status
  end

  test "audit history excludes otherwise eligible orders" do
    references = [
      { item_type: "Order", item_id: @order.id },
      { item_type: "Product", item_id: @product.id },
      { item_type: "ParticipantTicket", item_id: @ticket.id },
      { item_type: "Participant", item_id: @participant.id, order_id: @order.id }
    ]
    original_order = @order.attributes
    original_product = @product.attributes

    references.each do |reference|
      version = PaperTrail::Version.create!(**reference, event: "update")
      original_version = version.attributes
      output = StringIO.new

      LegacyOrderConversion.new(apply: true, output: output).call

      assert_includes output.string, "Skip order #{@order.id}: audit history requires review"
      assert_equal original_order, @order.reload.attributes
      assert_equal original_product, @product.reload.attributes
      assert_equal original_version, version.reload.attributes
      version.delete
    end
  end
test "multiple original orders consolidate without recreating their products" do
  other = orders(:one)
  payments(:open_payment).delete
  product = other.products.sole
  ticket = product.productable
  [other, product, ticket, ticket.participant].each { |record| record.update_columns(created_at: @date - 1.day) }
  original_prices = [product.price_cents, @product.price_cents]
  assert_no_difference ["Product.count", "ParticipantTicket.count", "Payment.count", "ActionMailer::Base.deliveries.size"] do
    LegacyOrderConversion.new(apply: true, output: StringIO.new).call
  end
  assert_equal "draft", other.reload.status
  assert_equal other.id, @product.reload.order_id
  assert_equal original_prices.sort, other.products.pluck(:price_cents).sort
  assert_not Order.exists?(@order.id)
end

test "mismatched timestamps and other ticket conflicts are reported" do
  @product.update_columns(created_at: @date + 1.second)
  output = StringIO.new
  LegacyOrderConversion.new(apply: true, output: output).call
  assert_match(/timestamps do not match/, output.string)
  assert_equal "submitted", @order.reload.status
end

test "a ticket in an existing basket prevents conversion of the conflicting order" do
  ticket = ParticipantTicket.create!(participant: @participant)
  draft = ticket.order
  output = StringIO.new
  LegacyOrderConversion.new(apply: true, output: output).call
  assert_match(/another active ticket/, output.string)
  assert_equal "submitted", @order.reload.status
  assert_equal draft.id, ticket.product.reload.order_id
end

test "a modern submitted order without payments is ignored" do
  @order.update_columns(created_at: LegacyOrderConversion::CUTOFF + 1.day)
  LegacyOrderConversion.new(apply: true, output: StringIO.new).call
  assert_equal "submitted", @order.reload.status
end

test "each payment status prevents conversion" do
  payment = Payment.create!(order: @order, amount_cents: @product.price_cents, description: "test", status: "failed")
  %w[paid failed cancelled expired open pending authorized].each do |status|
    payment.update_column(:status, status)
    output = StringIO.new
    LegacyOrderConversion.new(apply: true, output: output).call
    assert_match(/payment history/, output.string, status)
    assert_equal "submitted", @order.reload.status
  end
end

test "failure deleting a source rolls back the entire user's conversion" do
  draft = @order.user.orders.create!(status: "draft")
  original = Order.instance_method(:delete)
  Order.define_method(:delete) { raise "simulated failure" }
  begin
    assert_raises(RuntimeError) { LegacyOrderConversion.new(apply: true, output: StringIO.new).call }
  ensure
    Order.define_method(:delete, original)
  end
  assert_equal "submitted", @order.reload.status
  assert_equal @order.id, @product.reload.order_id
  assert_equal draft.id, @order.user.orders.drafts.sole.id
end

test "the main commit timestamp is an exclusive provenance cutoff" do
  cutoff = Time.utc(2026, 11, 8, 16, 46, 25)
  assert_equal cutoff, LegacyOrderConversion::CUTOFF
  [@order, @product, @ticket, @participant].each { |record| record.update_columns(created_at: cutoff) }
  LegacyOrderConversion.new(apply: true, output: StringIO.new).call
  assert_equal "submitted", @order.reload.status

  [@order, @product, @ticket, @participant].each { |record| record.update_columns(created_at: cutoff - 1.second) }
  LegacyOrderConversion.new(apply: true, output: StringIO.new).call
  assert_equal "draft", @order.reload.status
end
test "reports why a visitor ticket cannot be converted" do
  @participant.update_columns(participant_type: "visitor")
  output = StringIO.new
  LegacyOrderConversion.new(apply: true, output: output).call
  assert_includes output.string, "Skip order #{@order.id}: participant #{@participant.id} is a visitor; only players can have draft tickets"
  assert_equal "submitted", @order.reload.status
end

test "reports an invalidated ticket separately" do
  @ticket.update_columns(invalidated_at: Time.current)
  output = StringIO.new
  LegacyOrderConversion.new(apply: true, output: output).call
  assert_includes output.string, "Skip order #{@order.id}: participant ticket #{@ticket.id} has been invalidated"
  assert_equal "submitted", @order.reload.status
end
end
