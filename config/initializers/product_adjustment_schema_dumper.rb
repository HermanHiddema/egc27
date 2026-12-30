# The Ruby schema dumper does not otherwise include PostgreSQL triggers. Keep
# the immutable-adjustment trigger when later migrations regenerate schema.rb.
require "active_record/connection_adapters/postgresql_adapter"

module ProductAdjustmentSchemaDumper
  private

  def trailer(stream)
    trigger = @connection.select_one(<<~SQL)
      SELECT pg_get_functiondef(t.tgfoid) AS function_definition,
             pg_get_triggerdef(t.oid) AS trigger_definition
      FROM pg_trigger t
      WHERE t.tgrelid = to_regclass('product_adjustments')
        AND t.tgname = 'protect_applied_product_adjustments'
        AND NOT t.tgisinternal
    SQL
    if trigger
      stream.puts "  # PostgreSQL trigger protecting applied product adjustments."
      stream.puts "  execute <<~'SQL'"
      stream.puts trigger.fetch("function_definition").rstrip.lines.map { |line| "    #{line}" }.join + ";"
      stream.puts "    #{trigger.fetch('trigger_definition')};"
      stream.puts "  SQL"
    end
    super
  end
end

ActiveRecord::ConnectionAdapters::PostgreSQL::SchemaDumper.prepend(ProductAdjustmentSchemaDumper)
