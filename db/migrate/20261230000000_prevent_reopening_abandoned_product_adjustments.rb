class PreventReopeningAbandonedProductAdjustments < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE OR REPLACE FUNCTION protect_applied_product_adjustments() RETURNS trigger AS $$
      BEGIN
        IF OLD.status = 'applied' THEN
          RAISE EXCEPTION 'Applied product adjustments are immutable';
        END IF;
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        IF OLD.status = 'abandoned' AND NEW.status IS DISTINCT FROM OLD.status THEN
          RAISE EXCEPTION 'Abandoned product adjustments cannot change status';
        END IF;
        RETURN NEW;
      END;
      $$ LANGUAGE plpgsql;
    SQL
  end

  def down
    execute <<~SQL
      CREATE OR REPLACE FUNCTION protect_applied_product_adjustments() RETURNS trigger AS $$
      BEGIN
        IF OLD.status = 'applied' THEN
          RAISE EXCEPTION 'Applied product adjustments are immutable';
        END IF;
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
      END;
      $$ LANGUAGE plpgsql;
    SQL
  end
end
