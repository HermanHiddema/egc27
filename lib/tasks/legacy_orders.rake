namespace :legacy_orders do
  desc "Deprecated: historical Orders must not be converted to drafts"
  task convert_to_drafts: :environment do
    abort "This task is obsolete. Do not convert historical Orders to drafts; use the historical Order correction workflow."
  end
end
