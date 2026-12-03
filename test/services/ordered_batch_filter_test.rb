require "test_helper"

class OrderedBatchFilterTest < ActiveSupport::TestCase
  test "loads only enough ordered batches to find the requested matches" do
    template = participants(:visitor_one).attributes.except("id", "uuid", "egd_pin")
    rows = 65.times.map do |index|
      template.merge("first_name" => format("Batch%03d", index), "last_name" => "Filter",
        "admin_status" => index < 25 ? "canceled" : nil)
    end
    Participant.insert_all!(rows)
    scope = Participant.where(last_name: "Filter").includes(:user).order(:first_name, :id)
    selects = []
    subscriber = ->(_name, _start, _finish, _id, payload) do
      sql = payload[:sql]
      selects << sql if sql.match?(/SELECT .* FROM "participants"/i)
    end

    results = nil
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      results = OrderedBatchFilter.call(scope, limit: 10) { |participant| participant.status != "canceled" }
    end

    assert_equal (25...35).map { |index| format("Batch%03d", index) }, results.map(&:first_name)
    assert_equal 2, selects.size
    assert selects.all? { |sql| sql.match?(/LIMIT (?:\$\d+|20)/i) }
  end

  test "returns all matches when fewer than the limit are available" do
    scope = Participant.where(id: [participants(:one).id, participants(:two).id]).order(:id)
    assert_equal scope.to_a, OrderedBatchFilter.call(scope, limit: 10) { true }
  end
end
