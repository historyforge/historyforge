# frozen_string_literal: true

require 'csv'

class CensusCoverageImporter
  HEADERS = %w[locality_slug census_year expected_records target_basis source scope_note].freeze

  def self.template(localities)
    CSV.generate do |csv|
      csv << ['locality_name', *HEADERS]
      localities.each do |slug, name|
        spreadsheet_name = name.match?(/\A[\s\uFEFF]*[=+@-]/) ? "'#{name}" : name
        CensusYears.each { |year| csv << [spreadsheet_name, slug, year, nil, nil, nil, nil] }
      end
    end
  end

  def initialize(path)
    @path = path
  end

  # Validates the CSV and counts row outcomes. Applying writes the changes in one transaction.
  # @param apply [Boolean] whether to persist changes or preview them
  # @return [Hash{Symbol => Integer}] counts of created, updated, unchanged, and skipped rows
  # @raise [ArgumentError] for invalid CSV, with the row number for row validation errors
  def import(apply: false)
    table = CSV.read(@path, headers: true, return_headers: true, encoding: 'bom|utf-8')
    headers = table.headers
    missing = HEADERS - headers
    raise ArgumentError, "Missing CSV columns: #{missing.join(', ')}" if missing.any?
    named_headers = headers.select(&:present?)
    raise ArgumentError, 'Duplicate CSV column names' unless named_headers.uniq == named_headers

    # The explicit header row supplies the actual column count even if the
    # first data row contains surplus cells. Optional empty cells are harmless.
    rows = table.drop(1).map.with_index(2) do |row, number|
      if row.fields.each_with_index.any? { |value, index| value.present? && headers[index].blank? }
        raise ArgumentError, "Row #{number}: data in a column with no header"
      end

      [number, HEADERS.index_with { |key| row[key]&.strip.presence }]
    end
    seen = Set.new
    counts = { created: 0, updated: 0, unchanged: 0, skipped: 0 }
    CensusCoverage.transaction(requires_new: true) do
      slugs = rows.map { |_, row| row.fetch('locality_slug') }.compact.uniq
      localities = Locality.where(slug: slugs).reorder(:id).lock.index_by(&:slug)
      rows.each do |number, row|
        status = import_row(row, number, localities, seen, apply:)
        counts[status] += 1
      end
    end
    counts
  rescue CSV::MalformedCSVError => error
    raise ArgumentError, error.message
  end

  private

  def import_row(row, number, localities, seen, apply:)
    slug, year = row.values_at('locality_slug', 'census_year')
    locality = localities[slug]
    raise ArgumentError, "Row #{number}: unknown locality #{slug.inspect}" unless locality
    unless year&.match?(/\A\d{4}\z/) && CensusYears::YEARS.include?(year.to_i)
      raise ArgumentError, "Row #{number}: unsupported census year #{year.inspect}"
    end
    raise ArgumentError, "Row #{number}: duplicate locality and census year" unless seen.add?([slug, year])

    attributes = row.except('locality_slug', 'census_year')
    return :skipped if attributes.values.all?(&:nil?)

    coverage = locality.census_coverages.find_or_initialize_by(census_year: year.to_i)
    coverage.assign_attributes(attributes)
    status = coverage.new_record? ? :created : (coverage.changed? ? :updated : :unchanged)
    apply ? coverage.save! : coverage.validate!
    status
  rescue ActiveRecord::RecordInvalid => error
    raise ArgumentError, "Row #{number}: #{error.record.errors.full_messages.to_sentence}"
  end
end
