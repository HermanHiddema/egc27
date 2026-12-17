class PrepareOrderLifecycle < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :orders, name: "orders_status_valid"
    add_check_constraint :orders, "status IN ('draft', 'submitted', 'canceled')", name: "orders_status_valid"
    add_check_constraint :orders, "status <> 'canceled' OR cancelled_at IS NOT NULL", name: "canceled_orders_have_timestamp"
    change_column_default :orders, :status, from: "submitted", to: "draft"
  end

  def down
    change_column_default :orders, :status, from: "draft", to: "submitted"
    remove_check_constraint :orders, name: "canceled_orders_have_timestamp"
    remove_check_constraint :orders, name: "orders_status_valid"
    add_check_constraint :orders, "status IN ('draft', 'submitted')", name: "orders_status_valid"
  end
end
