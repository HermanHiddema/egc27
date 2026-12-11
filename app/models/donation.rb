# == Schema Information
#
# Table name: donations
#
#  id                   :bigint           not null, primary key
#  show_in_sponsor_list :boolean          default(FALSE), not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  participant_id       :bigint           not null
#
# Indexes
#
#  index_donations_on_participant_id  (participant_id)
#
# Foreign Keys
#
#  fk_rails_...  (participant_id => participants.id)
#
class Donation < ApplicationRecord
  include FriendsPurchaseStatus

  has_paper_trail
  belongs_to :participant
  has_one :product, as: :productable, dependent: :destroy
  has_one :order, through: :product
  validate :participant_unchanged, on: :update

  def self.display_name
    "donation"
  end

  def description
    "Donation for #{participant.first_name} #{participant.last_name}"
  end

  private

  def participant_unchanged
    errors.add(:participant, "cannot be changed") if will_save_change_to_participant_id?
  end
end
