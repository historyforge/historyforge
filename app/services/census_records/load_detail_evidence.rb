# frozen_string_literal: true

module CensusRecords
  # Collects the household and matching evidence for a Census detail document.
  module LoadDetailEvidence
    Result = Data.define(:fellows, :match_suggestions)

    HOUSEHOLD_COLUMNS = %i[
      id reviewed_at created_by_id name_prefix first_name middle_name last_name name_suffix sex age occupation
    ].freeze

    # @param record [CensusRecord] The census row already authorized by the caller.
    # @param readable [Proc] Tests census year and row access for related records.
    # @param suggest_matches [Boolean] Whether the caller may see suggestions for this unlinked row.
    # @return [Result] Readable household rows and optional suggestions. When suggestions
    #   are unavailable, rows are read-only and contain only authorization and display fields.
    def self.call(record:, readable:, suggest_matches:)
      if suggest_matches
        # Matching reuses the memoized relation and needs the complete household rows.
        fellows = record.fellows.select(&readable)
        match_suggestions = People::LikelyMatches.call(record:, readable:)
        appearances = match_suggestions.flat_map(&:existing_appearances)
        ActiveRecord::Associations::Preloader.new(records: appearances, associations: :locality).call
      else
        columns = HOUSEHOLD_COLUMNS.dup
        columns << (record.year == 1950 ? :birth_month : :age_months)
        columns << :relation_to_head if record.year >= 1880
        fellows = record.fellows.select(*columns).readonly.select(&readable)
      end
      Result.new(fellows:, match_suggestions:)
    end
  end
end
