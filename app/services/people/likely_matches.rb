# frozen_string_literal: true

module People
  # Suggests existing people for a census row. Researchers confirm associations separately.
  class LikelyMatches
    # A person and the facts shown beside their name. Birth-year gaps are unsigned
    # and nil when either year is unknown. Existing appearances exclude the source row.
    Suggestion = Data.define(:person, :reason, :household_evidence, :birth_year_difference, :existing_appearances) do
      # @return [Boolean] Whether the conventional shortlist omitted this person.
      def household_only?
        reason.nil?
      end

      # @return [Array<String>] Name and household details worth displaying.
      #   Surname alone still contributes to ranking.
      def supporting_reasons
        return household_evidence.reasons if household_evidence
        return [] if household_only? || person.name_match_rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK

        [reason]
      end
    end

    AGE_TOLERANCE = 5

    # @param record [CensusRecord] The source row the researcher is matching.
    # @param readable [Proc, nil] Receives a census row and returns whether it may
    #   contribute visible evidence. Omit it to run conventional matching alone.
    # @return [Array<Suggestion>] Ranked, deduplicated suggestions.
    def self.call(record:, readable: nil)
      new(record:).call(readable:)
    end

    # @param record [CensusRecord] The source row.
    # @param single_census [Boolean, nil] A precomputed installation check. Pass nil
    #   to let the matcher check whether more than one census has data.
    def initialize(record:, single_census: nil)
      @record = record
      @single_census = single_census
    end

    # @param readable [Proc, nil] See {.call} for the visibility callback.
    # @return [Array<Suggestion>] Ranked suggestions, or an empty list when matching is unavailable.
    def call(readable: nil)
      @household_candidate_ids = nil
      return [] if unavailable_reason

      return conventional_matcher.call unless readable

      birth_year = matching_birth_year
      conventional = conventional_matcher(birth_year).call(limit: RankCandidates::MAX_SUGGESTIONS)
      discovery = HouseholdMatches.new(record:, readable:, birth_year:)
      household = discovery.call(conventional_ids: conventional.map { |suggestion| suggestion.person.id }.to_set)
      @household_candidate_ids = household.map { |match| match.person.id }.to_set
      RankCandidates.new(record:, readable:, birth_year:).call(conventional:, household:)
    end

    # @return [Integer, nil] The birth year implied by the source row's infant or whole-year age evidence.
    def matching_birth_year
      record.infant_birth_year || birth_year_from_age
    end

    # Explains why a known person is absent from the most recent suggestions.
    # @param person [Person] A person the caller has confirmed is absent.
    # @param suggestions [Array<Suggestion>] Results from the same instance's most recent #call.
    # @return [Symbol] A diagnostic reason, including when the shortlist or final limit was reached.
    def exclusion_reason(person:, suggestions:)
      return :suggestion_limit if @household_candidate_ids&.include?(person.id)

      unavailable_reason || conventional_matcher.exclusion_reason(person:, suggestions:)
    end

    private

    attr_reader :record

    def conventional_matcher(birth_year = matching_birth_year)
      ConventionalMatches.new(record:, birth_year:)
    end

    def unavailable_reason
      return :missing_name if record.first_name.blank? || record.last_name.blank?

      @single_census = CensusRecords::OnlyOneCensusYear.call if @single_census.nil?
      :single_census if @single_census
    end

    def birth_year_from_age
      age = record.age
      record.year - age if age && age >= 0 && age != 999
    end
  end
end
