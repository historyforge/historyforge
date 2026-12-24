# frozen_string_literal: true
require 'benchmark'
require 'csv'

namespace :import do
  desc 'Validate census coverage targets from FILE (set APPLY=1 to save)'
  task census_coverages: :environment do
    path = ENV.fetch('FILE', '')
    abort 'Provide a CSV path as FILE' unless File.file?(path)

    apply = ENV.fetch('APPLY', '0')
    abort 'APPLY must be 0 or 1' unless %w[0 1].include?(apply)
    counts = CensusCoverageImporter.new(path).import(apply: apply == '1')
    puts "#{apply == '1' ? 'Imported' : 'Dry run'}: #{counts.map { |status, count| "#{count} #{status}" }.join(', ')}"
  rescue ArgumentError => error
    abort error.message
  end

  desc 'Import census file into HistoryForge, updating if it exists'
  task census: :environment do
    year = ENV.fetch('YEAR', nil)
    raise ArgumentError, 'You must pass in a YEAR argument' if year.blank?

    csv_file = ENV.fetch('FILE', nil)
    raise ArgumentError, 'You must pass in a valid file path as the FILE argument' unless File.exist?(csv_file)

    Setting.load

    rows = CSV.read(csv_file, headers: true)
    # Fail early if 'id' column is present
    raise ArgumentError, "CSV file must not contain an 'id' column." if rows.headers.map(&:downcase).include?('id')

    rows_count = rows.size
    saved_count = 0

    rows.each_with_index do |row, _index|
      record = build_and_assign_census_record(row:, year:)
      saved_count += 1 if record.save
    end

    puts "Managed to load #{saved_count} of #{rows_count} records.\n"
  end

  desc 'Import census records in parallel from a CSV file'
  # rake import:census_parallel[1930,path/to/file.csv,true,true]
  task :census_parallel, %i[year file dry_run json] => :environment do |_, args|
    require 'parallel'
    require 'ruby-progressbar'
    validate_census_args!(args)
    year = args[:year]
    dry_run = parse_bool_arg(args[:dry_run])
    json_output = parse_bool_arg(args[:json])
    rows = CSV.read(args[:file], headers: true)
    raise ArgumentError, "CSV file must not contain an 'id' column." if rows.headers.map(&:downcase).include?('id')

    rows_count = rows.size
    puts "Starting #{dry_run ? 'dry run of' : 'import of'} #{rows_count} census records for year #{year}..."
    progress_output = json_output ? File.open(File::NULL, 'w') : $stdout
    progress = ProgressBar.create(title: 'Census', total: rows_count, format: '%t [%B] %c/%C', output: progress_output)

    results = without_census_sql_logging do
      parallel_census_rows(rows, year:, dry_run:, progress:)
    end
    summarize_results(results:, type: 'census', dry_run:, json_output:)
  ensure
    progress_output.close if json_output && progress_output
  end

  def without_census_sql_logging
    original_logger = ActiveRecord::Base.logger
    null_logger = Logger.new(IO::NULL)
    ActiveRecord::Base.logger = null_logger
    yield
  ensure
    ActiveRecord::Base.logger = original_logger
    null_logger&.close
  end

  # Load a single consistent settings snapshot. Current and PaperTrail state
  # belong to the worker thread; the caller's context is restored before mapping.
  def parallel_census_rows(rows, year:, dry_run:, progress:)
    settings = Current.set(settings: nil) { Setting.load }.freeze
    pool = ActiveRecord::Base.connection_pool
    workers = [Etc.nprocessors, pool.size].min
    finished = ->(*) { progress.increment }
    Parallel.map(rows.each_with_index, in_threads: workers, finish: finished) do |row, index|
      Rails.application.executor.wrap do
        pool.with_connection(prevent_permanent_checkout: true) do
          Current.set(settings:) do
            PaperTrail.request(enabled: false) { process_census_row(row:, index:, year:, dry_run:) }
          end
        end
      end
    end
  end

  def validate_census_args!(args)
    raise ArgumentError, 'You must provide a YEAR' if args[:year].blank?
    raise ArgumentError, 'You must provide a valid FILE path' unless File.exist?(args[:file])
  end

  def process_census_row(row:, index:, year:, dry_run:)
    simulated = nil
    committed = ActiveRecord::Base.transaction(requires_new: true) do
      record = build_and_assign_census_record(row:, year:)
      result = save_and_review_census_row(record:, index:)
      next result unless dry_run

      simulated = result
      raise ActiveRecord::Rollback
    end
    simulated || committed || raise(ActiveRecord::RecordNotSaved, 'Census row transaction rolled back')
  rescue StandardError => error
    { index:, status: :error, errors: [error.message], data: row.to_h }
  end

  def build_and_assign_census_record(row:, year:)
    record = build_census_record(row:, year:)
    assign_census_attributes(record:, row:, year:)
    record.created_by = User.first
    assign_census_building(record:, row:)
    record
  end

  # Run the usual Person-generation policy while the transaction can still be
  # simulated. The generation lock reloads the Census row, clearing the saved
  # review change before the corresponding after-commit callback checks it.
  # @return [Hash] A successful row result with warnings for invalid Person data.
  def save_and_review_census_row(record:, index:)
    record.save!
    record.review!(record.created_by)
    raise ActiveRecord::RecordInvalid, record unless record.reviewed?

    generation = record.auto_generate_person_record
    result = { index:, status: :ok }
    if generation&.status == :invalid
      result[:warnings] = ["Person generation failed: #{generation.person.errors.full_messages.to_sentence}"]
    end
    result
  end

  # Preserve locality on legacy CSVs with one matching row. An omitted
  # locality must never select arbitrarily from overlapping sheet lines.
  def build_census_record(row:, year:)
    model = CensusRecord.for_year(year)
    identity = {
      city: row['City'],
      ward: row['Ward'],
      page_number: row['Sheet'],
      page_side: row['Side'],
      line_number: row['Line']
    }
    identity[:enum_dist] = row['Enum Dist'] if model.column_names.include?('enum_dist')
    matches = model.where(identity)
    if (name = row['Locality'].presence)
      locality = Locality.find_or_create_by!(name:) { |place| place.short_name = name }
      return matches.find_or_initialize_by(locality:)
    end

    candidates = matches.limit(2).to_a
    if candidates.length > 1
      raise ArgumentError, 'Multiple Census rows match this sheet and line. Provide a Locality to identify the row.'
    end

    candidates.first || matches.new
  end

  def assign_census_attributes(record:, row:, year:)
    row.each do |key, value|
      next if value.blank? || key == 'Locality'
      dc_attribute = DataDictionary.field_from_label(key, year)&.downcase&.strip
      next unless dc_attribute && record.has_attribute?(dc_attribute) && dc_attribute != 'person_id'

      record[dc_attribute] =
        if value == 'Yes'
          true
        elsif dc_attribute == 'language'
          DataDictionary.code_from_label(value, dc_attribute)
        else
          value
        end
    end
    record.county ||= row['County']
    record.state  ||= row['State']
  end

  def assign_census_building(record:, row:)
    record.building = BuildingFromAddress.new(record, latitude: row['Latitude'], longitude: row['Longitude']).perform
  end

  require 'json'

  def summarize_results(results:, type:, dry_run:, json_output: false)
    successes = results.count { |r| r[:status] == :ok }
    failures = results.select { |r| r[:status] == :error }
    warnings = results.filter_map do |row|
      { index: row.fetch(:index) + 1, warnings: row[:warnings] } if row[:warnings].present?
    end

    if json_output
      print_json_summary(type:, dry_run:, results:, successes:, failures:, warnings:)
    else
      print_text_summary(type:, dry_run:, results:, successes:, failures:, warnings:)
    end
  end

  def print_json_summary(type:, dry_run:, results:, successes:, failures:, warnings:)
    puts({
      type:,
      mode: dry_run ? 'dry_run' : 'import',
      total: results.size,
      successful: successes,
      failed: failures.size,
      errors: failures.map { |f| format_failure_json(f) },
      warnings:
    }.to_json)
  end

  def format_failure_json(failure)
    {
      index: failure[:index] + 1,
      errors: failure[:errors],
      data: failure[:data]
    }
  end

  def print_text_summary(type:, dry_run:, results:, successes:, failures:, warnings:)
    failures.any? && print_failures(failures:, dry_run:)
    warnings.each do |row|
      puts "\n⚠️ Row #{row.fetch(:index)}: #{row.fetch(:warnings).join('; ')}"
    end
    puts "\n✅ #{dry_run ? 'Would import' : 'Successfully imported'} #{successes} of #{results.size} #{type} records."
  end

  def print_failures(failures:, dry_run:)
    grouped = failures.group_by { |f| f[:errors].join('; ') }

    puts "\n⚠️ Failed to #{dry_run ? 'simulate' : 'import'} #{failures.size} records in #{grouped.keys.size} error group(s):"

    grouped.each do |error_message, group|
      row_indices = group.map { |f| f[:index] + 1 }
      ids = group.filter_map { |f| f[:data]['id'] }.uniq
      puts "\n--- #{group.size} record(s) failed with error: #{error_message} ---"
      puts "Rows: #{row_indices.inspect}"
      puts "IDs: #{ids.inspect}" unless ids.empty?
    end
  end

  def parse_bool_arg(value) # rubocop:disable Naming/PredicateMethod
    return false if value.nil?

    value = value.to_s.strip
    value = value.split('=').last if value.include?('=')
    value.downcase == 'true'
  end
end
