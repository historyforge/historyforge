# frozen_string_literal: true

json.filters do
  CensusFiltersGenerator.generate(json, census_definition.form_fields)
end
