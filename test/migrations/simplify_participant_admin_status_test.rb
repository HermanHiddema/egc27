require "test_helper"
require Rails.root.join("db/migrate/20261202120000_simplify_participant_admin_status")

class SimplifyParticipantAdminStatusTest < ActiveSupport::TestCase
  test "migrates old overrides without changing financial records" do
    canceled = participants(:one)
    refund_pending = participants(:two)
    refunded = participants(:three)
    canceled.update_column(:admin_status, "participation_canceled")
    refund_pending.update_column(:admin_status, "needs_refund")
    refunded.update_column(:admin_status, "ticket_refunded")
    financial_snapshot = [Payment, Refund, Settlement, Order, Product, ParticipantTicket].map do |model|
      model.order(:id).map(&:attributes)
    end

    SimplifyParticipantAdminStatus.new.up

    assert_equal "canceled", canceled.reload.admin_status
    assert_nil refund_pending.reload.admin_status
    assert_nil refunded.reload.admin_status
    assert_equal financial_snapshot, [Payment, Refund, Settlement, Order, Product, ParticipantTicket].map { |model| model.order(:id).map(&:attributes) }
  end
end
