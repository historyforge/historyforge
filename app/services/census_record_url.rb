# frozen_string_literal: true

# Generates record URLs from schedule identity and a table-local record ID.
module CensusRecordUrl
  module_function

  # @return [String] The canonical numeric record path.
  def path(record, **options)
    routes.census_record_path(**options, **route_options(record))
  end

  # @return [String] The absolute canonical record URL used by evidence and metadata.
  def canonical(record, **options)
    routes.census_record_url(**options, **route_options(record))
  end

  # @return [Hash] Named route parameters, suitable for request-bound helpers.
  def route_options(record)
    definition = record.census_definition
    { jurisdiction: definition.jurisdiction, year: definition.year, id: record.id }
  end

  def routes
    Rails.application.routes.url_helpers
  end

  private_class_method :routes
end
