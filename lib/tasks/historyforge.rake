# frozen_string_literal: true

namespace :historyforge do
  desc 'Run the read-only person matching diagnostic (SAMPLE, SEED, REVIEWER_ID, MANIFEST, OUTPUT, HOUSEHOLD=1)'
  task diagnose_matching: :environment do
    sample_size = Integer(ENV.fetch('SAMPLE', '5000'), 10)
    seed = Integer(ENV.fetch('SEED', '42'), 10)
    reviewer_id = Integer(ENV['REVIEWER_ID'], 10) if ENV['REVIEWER_ID'].present?
    manifest = ENV['MANIFEST'].presence
    output = ENV.fetch('OUTPUT', "matching-diagnostic-#{Time.current.strftime('%Y%m%d-%H%M%S')}.csv")
    abort 'SAMPLE must be positive' unless sample_size.positive?
    abort 'REVIEWER_ID must identify an existing user' if reviewer_id && !User.exists?(reviewer_id)
    abort 'Specify either REVIEWER_ID or MANIFEST' if reviewer_id && manifest

    diagnostic = People::MatchingDiagnostic.new(sample_size:, seed:, reviewer_id:, manifest:, household: ENV['HOUSEHOLD'] == '1')
    summary = nil
    created_output = false
    begin
      File.open(output, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        created_output = true
        ApplicationRecord.transaction(isolation: :repeatable_read) do
          ApplicationRecord.connection.execute('SET TRANSACTION READ ONLY')
          summary = diagnostic.write(CSV.new(file))
        end
      end
    rescue StandardError
      File.delete(output) if created_output
      raise
    end

    evaluated = summary.fetch(:evaluated)
    rate = (100.0 * summary.fetch(:linked_person_suggested) / evaluated).round(1) if evaluated.positive?
    puts JSON.pretty_generate(summary.merge(linked_person_suggested_percent: rate, output: File.expand_path(output)))
  end
end
