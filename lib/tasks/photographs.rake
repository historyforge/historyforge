# frozen_string_literal: true

namespace :photographs do
  desc 'Preview photograph dates. Set APPLY=1 to save and REPORT to choose a new JSON Lines file.'
  task recover_dates: :environment do
    apply = ENV['APPLY'] == '1'
    stamp = Time.current.strftime('%Y%m%d-%H%M%S-%6N')
    path = ENV.fetch('REPORT') { Rails.root.join("tmp/photograph-dates-#{stamp}.jsonl") }
    puts "#{apply ? 'Applying' : 'Dry run'} — report: #{path}"
    File.open(path, 'wx', 0o600) do |file|
      puts Photographs::RecoverDates.new(report: file, apply:).call.to_json
    end
  end
end
