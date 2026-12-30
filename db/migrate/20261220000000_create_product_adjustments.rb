class CreateProductAdjustments < ActiveRecord::Migration[8.1]
  def up
    add_column :payments, :purchase_context, :jsonb
    create_table :product_adjustments do |t|
      t.references :product, null: false, foreign_key: true
      t.integer :sequence, null: false
      t.string :adjustment_type, null: false
      t.string :status, null: false
      t.date :effective_date
      t.references :admin, foreign_key: { to_table: :users }
      t.text :reason
      t.integer :additional_charge_cents, null: false, default: 0
      t.integer :refund_cents, null: false, default: 0
      t.string :currency, null: false, default: "EUR"
      t.jsonb :previous_state, null: false, default: {}
      t.jsonb :new_state, null: false, default: {}
      t.jsonb :calculation_inputs, null: false, default: {}
      t.jsonb :settlement_references, null: false, default: {}
      t.timestamps
    end
    add_index :product_adjustments, [:product_id, :sequence], unique: true
    add_index :product_adjustments, :product_id, unique: true,
      where: "adjustment_type <> 'initial_state' AND status = 'pending'",
      name: "index_product_adjustments_one_pending_per_product"
    add_check_constraint :product_adjustments,
      "(adjustment_type = 'initial_state' AND sequence = 0 AND status = 'applied' AND additional_charge_cents = 0 AND refund_cents = 0) OR (adjustment_type IN ('change', 'cancellation') AND sequence > 0)",
      name: "product_adjustments_type_and_sequence"
    add_check_constraint :product_adjustments, "status IN ('pending', 'applied', 'abandoned')", name: "product_adjustments_status"
    add_check_constraint :product_adjustments, "additional_charge_cents >= 0 AND refund_cents >= 0 AND (additional_charge_cents = 0 OR refund_cents = 0)",
      name: "product_adjustments_amounts"
    add_check_constraint :product_adjustments, "currency = 'EUR'", name: "product_adjustments_currency"

    execute <<~SQL
      CREATE FUNCTION protect_applied_product_adjustments() RETURNS trigger AS $$
      BEGIN
        IF OLD.status = 'applied' THEN
          RAISE EXCEPTION 'Applied product adjustments are immutable';
        END IF;
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
      END;
      $$ LANGUAGE plpgsql;
      CREATE TRIGGER protect_applied_product_adjustments
      BEFORE UPDATE OR DELETE ON product_adjustments
      FOR EACH ROW EXECUTE FUNCTION protect_applied_product_adjustments();
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Product adjustment history cannot be deleted" if select_value("SELECT 1 FROM product_adjustments LIMIT 1")

    drop_table :product_adjustments
    execute "DROP FUNCTION protect_applied_product_adjustments()"
    remove_column :payments, :purchase_context
  end
end
