namespace :order_correction do
  desc "Preview historical Order correction; set APPLY=1 to apply while the lock is enabled"
  task backfill: :environment do
    abort "APPLY must be 1 or unset" if ENV["APPLY"].present? && ENV["APPLY"] != "1"
    HistoricalOrderCorrectionRunner.new(apply: ENV["APPLY"] == "1").call
  end

  desc "Preview historical submitted unpaid Orders (read-only; no correction is performed)"
  task preview: :environment do
    abort "APPLY is not supported by this preview; no Orders have been changed" if ENV["APPLY"].present?
    HistoricalOrderCorrectionPreview.new.call
  end

  desc "Show the historical Order correction maintenance lock"
  task status: :environment do
    puts "Order correction lock: #{OrderCorrectionLock.enabled? ? 'enabled' : 'disabled'}"
  end

  desc "Enable the historical Order correction maintenance lock"
  task enable: :environment do
    OrderCorrectionLock.set!(true)
    puts "Order correction lock enabled"
  end

  desc "Disable the historical Order correction maintenance lock"
  task disable: :environment do
    OrderCorrectionLock.set!(false)
    puts "Order correction lock disabled"
  end
end
