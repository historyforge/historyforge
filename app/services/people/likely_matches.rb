# frozen_string_literal: true

module People
  class LikelyMatches
    Suggestion = Data.define(:person, :reason, :household_evidence) do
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
      return [] if unavailable_reason

      conventional = conventional_matcher.call
      return conventional unless readable

      household = HouseholdMatches.new(record:, readable:, birth_year: matching_birth_year).call.index_by { |match| match.person.id }
      combined = conventional.map do |suggestion|
        evidence = household.delete(suggestion.person.id)&.evidence
        suggestion.with(household_evidence: evidence)
      end
      combined + household.values.first(HouseholdMatches::MAX_MATCHES).map do |match|
        Suggestion.new(person: match.person, reason: nil, household_evidence: match.evidence)
      end
    end

    def matching_birth_year
      record.infant_birth_year || birth_year_from_age
    end

    # The caller has already checked that the person is absent from suggestions.
    def exclusion_reason(person:, suggestions:)
      unavailable_reason || conventional_matcher.exclusion_reason(person:, suggestions:)
    end

    private

    attr_reader :record

    def conventional_matcher
      ConventionalMatches.new(record:, birth_year: matching_birth_year)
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
