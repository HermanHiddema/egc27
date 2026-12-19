# == Schema Information
#
# Table name: order_correction_locks
#
#  id         :bigint           not null, primary key
#  enabled    :boolean          default(FALSE), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
class OrderCorrectionLock < ApplicationRecord
  MESSAGE = "Registration and checkout are temporarily unavailable while Orders are being reviewed. Please try again later.".freeze
  ADVISORY_LOCK_KEY = 1_397_703_821

  def self.enabled?
    find_by(id: 1)&.enabled? || false
  end

  def self.set!(enabled)
    with_advisory_lock(shared: false) { singleton.update!(enabled: enabled) }
  end

  def self.singleton
    find_or_create_by!(id: 1)
  end

  def self.unless_enabled
    with_advisory_lock { yield unless enabled? }
  end

  def self.with_advisory_lock(shared: true)
    connection_pool.with_connection do |connection|
      suffix = shared ? "_shared" : ""
      connection.execute("SELECT pg_advisory_lock#{suffix}(#{ADVISORY_LOCK_KEY})")
      begin
        yield
      ensure
        connection.execute("SELECT pg_advisory_unlock#{suffix}(#{ADVISORY_LOCK_KEY})")
      end
    end
  end
end
