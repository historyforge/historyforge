# frozen_string_literal: true

module People
  class LikelyMatches
    Suggestion = Data.define(:person, :reason, :household_evidence, :birth_year_difference, :existing_appearances) do
      def household_only?
        reason.nil?
      end
    end

    AGE_TOLERANCE = 5

    def self.call(record:, readable: nil)
      new(record:).call(readable:)
    end

    def initialize(record:, single_census: nil)
      @record = record
      @single_census = single_census
    end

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

    def matching_birth_year
      record.infant_birth_year || birth_year_from_age
    end

    # The caller has already checked that the person is absent from suggestions.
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
