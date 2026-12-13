# frozen_string_literal: true

module People
  # Suggests existing people for a census row. Researchers confirm associations separately.
  class LikelyMatches
    # A person and the facts shown beside their name. Birth-year gaps are unsigned
    # and nil when either year is unknown. Existing appearances exclude the source row.
    Suggestion = Data.define(:person, :reason, :household_evidence, :birth_year_difference, :existing_appearances,
                             :name_rarity, :adaptive_age_match) do
      def initialize(person:, reason: nil, household_evidence: nil, birth_year_difference: nil, existing_appearances: [],
                     name_rarity: nil, adaptive_age_match: false)
        super
      end

      # @return [Boolean] Whether household discovery was the only path to the suggestion.
      def household_only?
        reason.nil? && !adaptive_age_match
      end

      # @return [Array<String>] Name and household details worth displaying.
      #   Surname alone still contributes to ranking.
      def supporting_reasons
        return [name_rarity.reason, *household_evidence&.reasons].uniq if adaptive_age_match
        return household_evidence.reasons if household_evidence
        return [] if reason.nil? || person.name_match_rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK

        [reason]
      end
    end

    AGE_TOLERANCE = 5

    # @return [Integer, nil] The installation-wide full-name frequency from the
    #   most recent unified match, capped at one above the uncommon limit.
    attr_reader :full_name_frequency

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
      @contextual_candidate_ids = nil
      @census_conflict_ids = nil
      @full_name_frequency = nil
      return [] if unavailable_reason

      return conventional_matcher.call unless readable

      birth_year = matching_birth_year
      conventional = conventional_matcher(birth_year).call(limit: RankCandidates::MAX_SUGGESTIONS)
      conventional_ids = conventional.map { |suggestion| suggestion.person.id }
      names = NameRarity.new(record:).call
      @full_name_frequency = names.full_name_frequency
      distinctive = DistinctiveMatches.new(record:, birth_year:).call(rarity: names.evidence.except(*conventional_ids))
      shortlisted_ids = (conventional_ids + distinctive.map { |suggestion| suggestion.person.id }).to_set
      household = HouseholdMatches.new(record:, readable:, birth_year:).call(shortlisted_ids:)
      @contextual_candidate_ids = (household + distinctive).map { |match| match.person.id }.to_set
      ranker = RankCandidates.new(record:, readable:, birth_year:)
      result = ranker.call(conventional:, household:, distinctive:, rarity: names.evidence)
      @census_conflict_ids = result.census_conflict_ids
      result.suggestions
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
      return :conflicting_same_census_appearance if @census_conflict_ids&.include?(person.id)
      return :suggestion_limit if @contextual_candidate_ids&.include?(person.id)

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
