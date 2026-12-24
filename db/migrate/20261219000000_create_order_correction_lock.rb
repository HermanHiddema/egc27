class CreateOrderCorrectionLock < ActiveRecord::Migration[8.1]
  def up
    create_table :order_correction_locks do |t|
      t.boolean :enabled, null: false, default: false
      t.timestamps
    end
    add_check_constraint :order_correction_locks, "id = 1", name: "order_correction_lock_singleton"
    execute "INSERT INTO order_correction_locks (id, enabled, created_at, updated_at) VALUES (1, FALSE, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)"
  end

  def down
    drop_table :order_correction_locks
  end
end
