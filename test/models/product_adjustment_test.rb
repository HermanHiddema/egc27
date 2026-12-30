require "test_helper"

# == Schema Information
#
# Table name: product_adjustments
#
#  id                      :bigint           not null, primary key
#  additional_charge_cents :integer          default(0), not null
#  adjustment_type         :string           not null
#  calculation_inputs      :jsonb            not null
#  currency                :string           default("EUR"), not null
#  effective_date          :date
#  new_state               :jsonb            not null
#  previous_state          :jsonb            not null
#  reason                  :text
#  refund_cents            :integer          default(0), not null
#  sequence                :integer          not null
#  settlement_references   :jsonb            not null
#  status                  :string           not null
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  admin_id                :bigint
#  product_id              :bigint           not null
#
# Indexes
#
#  index_product_adjustments_on_admin_id                 (admin_id)
#  index_product_adjustments_on_product_id               (product_id)
#  index_product_adjustments_on_product_id_and_sequence  (product_id,sequence) UNIQUE
#  index_product_adjustments_one_pending_per_product     (product_id) UNIQUE WHERE (((adjustment_type)::text <> 'initial_state'::text) AND ((status)::text = 'pending'::text))
#
# Foreign Keys
#
#  fk_rails_...  (admin_id => users.id)
#  fk_rails_...  (product_id => products.id)
#
class ProductAdjustmentTest < ActiveSupport::TestCase
  setup do
    @product = products(:two)
    context = ProductInitialSnapshot.capture(order: @product.order, order_snapshot: PaymentOrderSnapshot.capture(@product.order))
    snapshot = context.fetch(@product.id.to_s).merge("payment" => { "id" => payments(:paid_payment).id }, "snapshot_created_at" => Time.current.iso8601)
    @initial = @product.product_adjustments.create!(adjustment_type: "initial_state", sequence: 0,
      status: "applied", new_state: snapshot)
  end

  test "initial state is labeled and excluded from actual adjustments" do
    assert_equal "Initial state", @initial.label
    assert_empty @product.product_adjustments.actual_adjustments
    assert_equal %w[initial_state change cancellation], ProductAdjustment::TYPES
  end

  test "initial and applied records are immutable through model and database" do
    assert_not @initial.update(reason: "changed")
    assert_not @initial.destroy
    assert_raises(ActiveRecord::StatementInvalid) do
      ProductAdjustment.transaction(requires_new: true) do
        ProductAdjustment.where(id: @initial.id).update_all(reason: "changed")
      end
    end
    pending = create_next
    assert pending.update(status: "applied")
    assert_not pending.update(reason: "changed")
    assert_not pending.destroy
  end

  test "allocates sequences and permits only one pending adjustment" do
    first = create_next
    assert_equal 1, first.sequence
    assert_equal "Adjustment 1", first.label
    assert_not first.update(sequence: 4)
    first.reload
    assert_raises(ActiveRecord::RecordNotSaved) { create_next }
    first.update!(status: "applied")
    assert_equal 2, create_next.sequence
  end

  test "changes and cancellations use product properties without duplicating associations" do
    change = create_next
    assert_equal "all_events", change.reload.previous_state.dig("product_properties", "attendance_option")
    assert_equal "weekend_only", change.new_state.dig("product_properties", "attendance_option")
    assert_not change.update(previous_state: change.previous_state.merge("product_id" => @product.id))
    change.reload.update!(status: "applied")

    cancellation = ProductAdjustment.create_next!(product: @product, adjustment_type: "cancellation", status: "pending",
      admin: users(:admin), effective_date: Date.current, previous_state: change.new_state.merge("canceled" => false))
    assert_equal change.new_state.fetch("product_properties"), cancellation.previous_state.fetch("product_properties")
    assert_not cancellation.update(new_state: { "product_properties" => {}, "order_id" => @product.order_id })
  end

  test "an applied change requires nonempty before and after snapshots" do
    pending = ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "pending",
      admin: users(:admin), effective_date: Date.current, new_state: { product_properties: {} })

    assert_not pending.update(status: "applied")
    assert pending.errors[:previous_state].present?
    assert pending.errors[:new_state].present?
    assert_equal "pending", pending.reload.status

    before_properties = @initial.new_state.fetch("product_properties")
    assert pending.update(status: "applied", previous_state: { product_properties: before_properties },
      new_state: { product_properties: before_properties.merge("attendance_option" => "all_events") })
  end

  test "an applied cancellation requires matching product properties and explicit cancellation flags" do
    pending = ProductAdjustment.create_next!(product: @product, adjustment_type: "cancellation", status: "pending",
      admin: users(:admin), effective_date: Date.current)
    properties = @initial.new_state.fetch("product_properties")
    before_state = { product_properties: properties, canceled: false }
    after_state = { product_properties: properties, canceled: true }

    assert_not pending.update(status: "applied")
    assert pending.errors[:previous_state].present?
    assert pending.errors[:new_state].present?

    assert_not pending.update(status: "applied", previous_state: before_state.except(:canceled), new_state: after_state.merge(canceled: "true"))
    assert_includes pending.errors[:previous_state], "must explicitly record that the product was not canceled"
    assert_includes pending.errors[:new_state], "must explicitly record that the product is canceled"
    assert_not pending.update(status: "applied", previous_state: before_state,
      new_state: after_state.merge(product_properties: properties.merge("attendance_option" => "all_events")))
    assert_includes pending.errors[:new_state], "must preserve the product properties from the previous state"

    assert pending.reload.update(status: "applied", previous_state: before_state, new_state: after_state)
    pending.reload
    assert_equal false, pending.previous_state.fetch("canceled")
    assert_equal true, pending.new_state.fetch("canceled")
    assert_equal properties, pending.new_state.fetch("product_properties")
  end

  test "an abandoned change cannot be reopened after a later cancellation" do
    change = create_next
    change.update!(status: "abandoned")
    cancellation = record_applied_cancellation
    assert_equal 2, cancellation.sequence

    %w[pending applied].each do |status|
      assert_not change.reload.update(status:)
      assert_includes change.errors[:status], "cannot change after an adjustment is abandoned"
      assert_equal "abandoned", change.reload.status
    end
  end

  test "the database rejects applying a stale copy of an abandoned change after cancellation" do
    change = create_next
    stale_change = ProductAdjustment.find(change.id)
    change.update!(status: "abandoned")
    cancellation = record_applied_cancellation
    assert_equal "pending", stale_change.status

    error = assert_raises(ActiveRecord::StatementInvalid) do
      ProductAdjustment.transaction(requires_new: true) do
        stale_change.update!(status: "applied")
      end
    end

    assert_includes error.message, "Abandoned product adjustments cannot change status"
    assert_equal "abandoned", change.reload.status
    assert_equal "applied", cancellation.reload.status
  end

  test "actual adjustments cannot skip sequence numbers" do
    adjustment = @product.product_adjustments.new(sequence: 2, adjustment_type: "change", status: "pending",
      admin: users(:admin), effective_date: Date.current)
    assert_not adjustment.valid?
    assert_includes adjustment.errors[:sequence], "must be the next sequence"
  end

  test "an unpaid product cannot receive an incomplete initial state" do
    adjustment = ProductAdjustment.new(product: products(:one), sequence: 0, adjustment_type: "initial_state", status: "applied")
    assert_not adjustment.valid?
    assert_includes adjustment.errors[:product], "must belong to a paid order"
    assert_includes adjustment.errors[:new_state], "must contain the original product, pricing and successful payment details"
  end

  test "validates type, sequence, and financial direction" do
    invalid = @product.product_adjustments.new(sequence: 0, adjustment_type: "change", status: "pending",
      admin: users(:admin), effective_date: Date.current)
    assert_not invalid.valid?
    invalid.sequence = 2
    invalid.adjustment_type = "reinstatement"
    assert_not invalid.valid?
    invalid.adjustment_type = "change"
    invalid.additional_charge_cents = 1
    invalid.refund_cents = 1
    assert_not invalid.valid?
  end

  private

  def record_applied_cancellation
    properties = @initial.new_state.fetch("product_properties")
    ProductAdjustment.create_next!(product: @product, adjustment_type: "cancellation", status: "applied",
      admin: users(:admin), effective_date: Date.current,
      previous_state: { product_properties: properties, canceled: false },
      new_state: { product_properties: properties, canceled: true })
  end

  def create_next
    ProductAdjustment.create_next!(product: @product, adjustment_type: "change", status: "pending",
      admin: users(:admin), effective_date: Date.current,
      previous_state: { product_properties: { attendance_option: "all_events" } },
      new_state: { product_properties: { attendance_option: "weekend_only" } },
      calculation_inputs: { "refund_percentage" => 50 })
  end
end
