class HistoricalOrderCorrectionNoticesController < ApplicationController
  def destroy
    HistoricalOrderCorrectionNotice.where(user: current_user, dismissed_at: nil).update_all(dismissed_at: Time.current, updated_at: Time.current)
    redirect_back fallback_location: order_path, status: :see_other
  end
end
