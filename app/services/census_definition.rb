# frozen_string_literal: true

# Metadata shared by the records and forms for one census. Names are explicit
# so resolving one class does not load the other while Rails initializes it.
CensusDefinition = Data.define(:id, :jurisdiction, :year, :reference_date, :name, :model_name,
                               :association_name, :form_fields_name, :route_key, :year_in_words,
                               :source_guide_url, :age_decoder) do
  # @param source_guide_url [String, nil] A finding aid for the original census schedule.
  # @param age_decoder [Symbol, nil] An optional source-specific interpretation of an age code.
  def initialize(source_guide_url: nil, age_decoder: nil, **attributes)
    super(**attributes, source_guide_url:, age_decoder:)
  end

  # @return [Hash{Symbol => String, Integer}] The `:jurisdiction` and `:year` values that identify the census in canonical URLs.
  def route_options
    { jurisdiction:, year: }
  end

  # @return [String] The historical preference key, or the ID of a newer schedule.
  def search_key
    year_in_words || id
  end

  # @return [Class<CensusRecord>] The ActiveRecord class for this census.
  def model
    model_name.constantize
  end

  # @return [Class<CensusFormFieldConfig>] The configuration class for this census.
  def form_fields
    form_fields_name.constantize
  end
end
