require "test_helper"
require "stringio"

class ProductAdjustmentSchemaTest < ActiveSupport::TestCase
  test "schema dumps retain the database immutability and abandoned status checks" do
    output = StringIO.new
    ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, output)
    assert_includes output.string, "FUNCTION public.protect_applied_product_adjustments()"
    assert_includes output.string, "TRIGGER protect_applied_product_adjustments"
    assert_includes output.string, "Abandoned product adjustments cannot change status"
  end
end
