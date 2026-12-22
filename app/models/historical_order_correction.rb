# == Schema Information
#
# Table name: historical_order_corrections
#
#  id               :bigint           not null, primary key
#  restoration_mode :string           not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  order_id         :bigint           not null
#
# Indexes
#
#  index_historical_order_corrections_on_order_id  (order_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (order_id => orders.id)
#
class HistoricalOrderCorrection < ApplicationRecord
  belongs_to :order
  has_many :historical_order_correction_items, dependent: :restrict_with_exception
end
