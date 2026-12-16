require "test_helper"

class PaymentOrderSnapshotTest < ActiveSupport::TestCase
  test "loads ticket participants in one query when capturing a group order" do
    participants = 3.times.map do
      participant = participants(:three).dup
      participant.uuid = SecureRandom.uuid
      participant.egd_pin = nil
      participant.save!
      participant
    end
    order = participants.first.order
    selects = []
    subscriber = ->(_name, _start, _finish, _id, payload) do
      selects << payload[:sql] if payload[:sql].match?(/SELECT .* FROM "participants"/i)
    end

    snapshot = nil
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      snapshot = PaymentOrderSnapshot.capture(order)
    end

    assert_equal 1, selects.size
    assert_equal participants.map(&:id).sort, snapshot.fetch("products").map { |product| product.fetch("details").fetch("participant_id") }.sort
    participants.each do |participant|
      item = snapshot.fetch("products").find { |product| product.fetch("details").fetch("participant_id") == participant.id }
      assert_equal participant.attributes.slice("first_week", "second_week", "weekend", "age_group"), item.fetch("details").fetch("attendance")
    end
  end
end
