# == Schema Information
#
# Table name: historical_order_correction_notices
#
#  id           :bigint           not null, primary key
#  dismissed_at :datetime
#  ticket_only  :boolean          default(FALSE), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  user_id      :bigint           not null
#
# Indexes
#
#  index_historical_order_correction_notices_on_user_id  (user_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class HistoricalOrderCorrectionNotice < ApplicationRecord
  belongs_to :user
end
