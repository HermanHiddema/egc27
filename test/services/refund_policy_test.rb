require "test_helper"

class RefundPolicyTest < ActiveSupport::TestCase
  test "refund percentages include each policy boundary" do
    {
      Date.new(2027, 1, 31) => 100,
      Date.new(2027, 2, 1) => 50,
      Date.new(2027, 3, 31) => 50,
      Date.new(2027, 4, 1) => 25,
      Date.new(2027, 6, 30) => 25,
      Date.new(2027, 7, 1) => 0
    }.each do |date, percentage|
      assert_equal percentage, RefundPolicy.percentage_on(date)
    end
  end

  test "rounds half cents up using integer arithmetic" do
    assert_equal 51, RefundPolicy.refund_cents(amount_cents: 101, effective_date: Date.new(2027, 2, 1))
    assert_equal 26, RefundPolicy.refund_cents(amount_cents: 102, effective_date: Date.new(2027, 4, 1))
  end

  test "rejects invalid dates and amounts" do
    assert_raises(ArgumentError) { RefundPolicy.percentage_on("2027-01-31") }
    [-1, 1.5, nil].each do |amount|
      assert_raises(ArgumentError) { RefundPolicy.refund_cents(amount_cents: amount, effective_date: Date.new(2027, 1, 1)) }
    end
  end
end
