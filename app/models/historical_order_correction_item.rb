# == Schema Information
#
# Table name: historical_order_correction_items
#
#  id                             :bigint           not null, primary key
#  outcome                        :string           not null
#  created_at                     :datetime         not null
#  updated_at                     :datetime         not null
#  historical_order_correction_id :bigint           not null
#  original_product_id            :bigint           not null
#  replacement_product_id         :bigint
#
# Indexes
#
#  idx_on_replacement_product_id_198a9808b6                        (replacement_product_id)
#  index_correction_items_on_correction_id                         (historical_order_correction_id)
#  index_historical_order_correction_items_on_original_product_id  (original_product_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (historical_order_correction_id => historical_order_corrections.id)
#  fk_rails_...  (original_product_id => products.id)
#  fk_rails_...  (replacement_product_id => products.id) ON DELETE => nullify
#
class HistoricalOrderCorrectionItem < ApplicationRecord
  belongs_to :historical_order_correction
  belongs_to :original_product, class_name: "Product"
  belongs_to :replacement_product, class_name: "Product", optional: true
end
