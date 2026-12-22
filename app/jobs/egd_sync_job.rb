# Refreshes the rank and rating of every participant that has a valid EGD pin
# from the European Go Database. Runs periodically (see config/recurring.yml)
# and can be triggered manually by admins from the participant list. When a
# participant id is given, only that participant is refreshed; this is used
# whenever a participant's EGD pin changes.
class EgdSyncJob < ApplicationJob
  queue_as :default

  def perform(participant_id = nil)
    OrderCorrectionLock.unless_enabled { sync_participants(participant_id) }
  end

  private

  def sync_participants(participant_id)
    lookup = EgdLookupService.new
    updated = 0

    participants = Participant.where.not(egd_pin: [nil, ""])
    participants = participants.where(id: participant_id) if participant_id

    participants.find_each do |participant|
      updated += 1 if sync(participant, lookup)
    end

    Rails.logger.info("EGD sync finished updated=#{updated}")
    updated
  end

  def sync(participant, lookup)
    pin = participant.egd_pin.to_s.strip
    entry = lookup.find_by_pin(pin: pin)
    return false if entry.blank?
    # The API resolves a PIN exactly, but a mismatched answer is never applied.
    return false unless entry[:egd_pin].to_s == pin

    rank = entry[:playing_strength]
    rating = entry[:rating]
    return false if rank.blank? && rating.blank?

    participant.rank = rank if rank.present?
    participant.rating = rating if rating.present?
    return false unless participant.changed?

    unless participant.save
      Rails.logger.warn(
        "EGD sync failed for participant=#{participant.id} errors=#{participant.errors.full_messages.join(", ")}"
      )
      return false
    end

    true
  end
end
