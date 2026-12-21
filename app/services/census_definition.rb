# frozen_string_literal: true

# Metadata shared by the records and forms for one census. Names are explicit
# so resolving one class does not load the other while Rails initializes it.
CensusDefinition = Data.define(:id, :jurisdiction, :year, :reference_date, :name, :model_name,
                               :association_name, :form_fields_name, :route_key, :year_in_words) do
  # @return [Class<CensusRecord>] The ActiveRecord class for this census.
  def model
    model_name.constantize
  end

  # @return [Class<CensusFormFieldConfig>] The configuration class for this census.
  def form_fields
    form_fields_name.constantize
  end
end
