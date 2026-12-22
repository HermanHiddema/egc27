require "test_helper"

class OrderCorrectionLockConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "enabling waits for an in-flight protected write and persists across connections" do
    OrderCorrectionLock.set!(false)
    locked = Queue.new
    release = Queue.new
    attempted = Queue.new
    done = Queue.new
    writer = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        OrderCorrectionLock.with_advisory_lock do
          locked << true
          release.pop
        end
      end
    end
    locked.pop
    maintainer = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        attempted << true
        OrderCorrectionLock.set!(true)
        done << true
      end
    end
    attempted.pop
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    until maintainer.status == "sleep" || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      Thread.pass
    end
    assert done.empty?, "lock was enabled before the in-flight write finished"
    release << true
    writer.value
    maintainer.value
    assert OrderCorrectionLock.enabled?
    assert OrderCorrectionLock.connection_pool.with_connection { OrderCorrectionLock.find(1).enabled? }
  ensure
    release << true if writer&.alive?
    writer&.join
    maintainer&.join
    OrderCorrectionLock.set!(false)
  end
end
