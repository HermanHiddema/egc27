class AddDeferredTicketToParticipants < ActiveRecord::Migration[8.1]
  def change
    add_column :participants, :ticket_addition_deferred, :boolean, null: false, default: false
  end
end
