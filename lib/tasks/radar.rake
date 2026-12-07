namespace :radar do
  desc "Import an immutable Platform history archive (IMPORT_PATH)"
  task import: :environment do
    puts "Imported #{HistoryImport.call(ENV.fetch("IMPORT_PATH"))} observations"
  end

  desc "Collect all configured providers once"
  task collect: :environment do
    Collector.collect_all
  end
end
