class CreateHistoricalOrderCorrections < ActiveRecord::Migration[8.1]
  def change
    create_table :historical_order_corrections do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      t.string :restoration_mode, null: false
      t.timestamps
    end

    create_table :historical_order_correction_items do |t|
      t.references :historical_order_correction, null: false, foreign_key: true, index: { name: "index_correction_items_on_correction_id" }
      t.references :original_product, null: false, foreign_key: { to_table: :products }, index: { unique: true }
      t.references :replacement_product, foreign_key: { to_table: :products }
      t.string :outcome, null: false
      t.timestamps
    end
  end
end
