namespace :legacy_orders do
  desc "Report legacy order conversion; set APPLY=1 to apply"
  task convert_to_drafts: :environment do
    abort "APPLY must be 1 or unset" if ENV["APPLY"].present? && ENV["APPLY"] != "1"
    LegacyOrderConversion.new(apply: ENV["APPLY"] == "1").call
  end
end
