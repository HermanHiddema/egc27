require "test_helper"

class HistoricalOrderCorrectionNoticesControllerTest < ActionDispatch::IntegrationTest
  test "a user can dismiss only their own persistent correction notice" do
    owner = users(:one)
    own_notice = HistoricalOrderCorrectionNotice.create!(user: owner, ticket_only: true)
    other_notice = HistoricalOrderCorrectionNotice.create!(user: users(:two), ticket_only: false)
    sign_in owner

    get root_path
    assert_select "[role=status]", text: /Earlier unpaid hostel bookings or other products may need to be added again/
    delete historical_order_correction_notice_path
    assert_response :see_other
    assert_not_nil own_notice.reload.dismissed_at
    assert_nil other_notice.reload.dismissed_at
    get root_path
    assert_select "[role=status]", text: /Earlier unpaid hostel bookings or other products may need to be added again/, count: 0
  end
end
