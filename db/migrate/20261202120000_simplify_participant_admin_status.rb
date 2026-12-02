class SimplifyParticipantAdminStatus < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE participants SET admin_status = 'canceled' WHERE admin_status = 'participation_canceled'"
    execute "UPDATE participants SET admin_status = NULL WHERE admin_status IN ('needs_refund', 'ticket_refunded')"
  end

  def down
    execute "UPDATE participants SET admin_status = 'participation_canceled' WHERE admin_status = 'canceled'"
  end
end
