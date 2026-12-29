# frozen_string_literal: true

module People
  # Household rows used by the Person HTML cards, comparison tables and biography.
  module DetailPageHousehold
    COLUMNS = %i[
      id person_id reviewed_at created_by_id ward page_number page_side line_number
      name_prefix first_name middle_name last_name name_suffix sex age race pob occupation
      street_house_number street_prefix street_name street_suffix apartment_number
    ].freeze

    # @param record [CensusRecord] An authorized appearance on the Person page.
    # @param readable [Proc] Determines which peers the viewer may see.
    # @return [CensusHousehold::Result] Read-only peers in Census order, with ID breaking ties.
    def self.call(record:, readable:)
      columns = COLUMNS.dup
      columns << (record.year == 1950 ? :birth_month : :age_months)
      columns.concat(%i[relation_to_head marital_status]) if record.year >= 1880

      # Unreadable heads still matter when deciding whether a household is ambiguous.
      candidates = record.fellows.select(*columns).order(:id).readonly.to_a
      CensusHousehold.new(record:, readable:).call(candidates:)
    end
  end
end
