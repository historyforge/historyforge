# frozen_string_literal: true

module Buildings
  # Read-only Census rows for the Building HTML page, including its summary and JSON-LD.
  class DetailPageResidents < FindResidents
    COLUMNS = %i[
      id building_id person_id locality_id ward family_id dwelling_number
      name_prefix first_name middle_name last_name name_suffix sex age occupation
      street_house_number street_prefix street_name street_suffix apartment_number
    ].freeze

    private

    # Household grouping uses enumeration districts when the schedule has them.
    # The resident table displays relationship to head beginning in 1880.
    def load_records(records)
      model = records.klass
      columns = COLUMNS.dup
      columns << :enum_dist if model.column_names.include?('enum_dist')
      columns << :relation_to_head if model.year >= 1880
      records.select(*columns).readonly.to_a
    end
  end
end
