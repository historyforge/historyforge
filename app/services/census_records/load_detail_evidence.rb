# frozen_string_literal: true

module CensusRecords
  # Collects the household and matching evidence for a Census detail document.
  module LoadDetailEvidence
    Result = Data.define(:fellows, :match_suggestions)

    # @param record [CensusRecord] The census row already authorized by the caller.
    # @param readable [Proc] Tests census year and row access for related records.
    # @param suggest_matches [Boolean] Whether the caller may see suggestions for this unlinked row.
    # @return [Result] Readable fellows and optional suggestions. Nil suggestions mean the matching panel is unavailable.
    def self.call(record:, readable:, suggest_matches:)
      fellows = record.fellows.select(&readable)
      if suggest_matches
        match_suggestions = People::LikelyMatches.call(record:, readable:)
        appearances = match_suggestions.flat_map(&:existing_appearances)
        ActiveRecord::Associations::Preloader.new(records: appearances, associations: :locality).call
      end
      Result.new(fellows:, match_suggestions:)
    end
  end
end
