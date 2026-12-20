# frozen_string_literal: true

# Generates record URLs from schedule identity and a table-local record ID.
module CensusRecordUrl
  module_function

  # @return [String] An unslugged record path, or a descriptive path for a human-facing link.
  def path(record, descriptive: false, **options)
    routes.census_record_path(**options, **route_options(record, descriptive:))
  end

  # @return [String] The absolute canonical record URL used by evidence and metadata.
  def canonical(record, **options)
    routes.census_record_url(**options, **route_options(record))
  end

  # @return [Hash] Named route parameters, suitable for request-bound helpers.
  def route_options(record, descriptive: false)
    definition = record.census_definition
    id = descriptive ? DescriptiveRecordUrl.parameter(record.id, record.name) : record.id
    { jurisdiction: definition.jurisdiction, year: definition.year, id: }
  end

  def routes
    Rails.application.routes.url_helpers
  end

  private_class_method :routes
end
