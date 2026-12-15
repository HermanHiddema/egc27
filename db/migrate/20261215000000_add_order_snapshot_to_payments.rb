class AddOrderSnapshotToPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :payments, :order_snapshot, :jsonb
  end
end
