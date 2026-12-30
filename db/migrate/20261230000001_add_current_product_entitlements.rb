class AddCurrentProductEntitlements < ActiveRecord::Migration[8.1]
  def change
    add_column :products, :canceled_at, :datetime
    add_column :participant_tickets, :attendance_option_override, :string
  end
end
