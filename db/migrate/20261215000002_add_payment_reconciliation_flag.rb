class AddPaymentReconciliationFlag < ActiveRecord::Migration[8.1]
  def change
    add_column :payments, :reconciliation_required, :boolean, null: false, default: false
  end
end
