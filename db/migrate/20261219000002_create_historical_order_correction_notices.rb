class CreateHistoricalOrderCorrectionNotices < ActiveRecord::Migration[8.1]
  def change
    remove_foreign_key :historical_order_correction_items, :products, column: :replacement_product_id
    add_foreign_key :historical_order_correction_items, :products, column: :replacement_product_id, on_delete: :nullify

    create_table :historical_order_correction_notices do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.boolean :ticket_only, null: false, default: false
      t.datetime :dismissed_at
      t.timestamps
    end
  end
end
