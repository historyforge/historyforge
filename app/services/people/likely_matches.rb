# frozen_string_literal: true

module People
  class LikelyMatches
    Suggestion = Data.define(:person, :reason, :household_evidence) do
      def household_only?
        reason.nil?
      end
    end

    AGE_TOLERANCE = 5
    MAX_MATCHES = 20
    MAX_SURNAME_ONLY_MATCHES = 10

    REASONS = {
      1 => 'Same given or middle name and surname',
      2 => 'Known nickname and same surname',
      3 => 'Similar given or middle name and same surname',
      4 => 'Matching given name or nickname and similar surname',
      5 => 'Similar given or middle name and similar surname',
      6 => 'Given name and surname appear reversed',
      7 => 'Same surname only',
    }.freeze

    def self.call(record:, readable: nil)
      new(record:).call(readable:)
    end

    def initialize(record:, single_census: nil)
      @record = record
      @single_census = single_census
    end

    def call(readable: nil)
      return [] if unavailable_reason

      conventional = conventional_suggestions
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
      reason = unavailable_reason
      return reason if reason
      return :sex_mismatch unless person.sex == record.sex

      window = birth_year_window
      return :birth_year_outside_window if person.birth_year && window && !window.cover?(person.birth_year)

      name_rank = ranked_people(eligible: eligible_people.where(id: person.id)).pick('best_name.name_match_rank')
      return :no_matching_name unless name_rank
      if name_rank == REASONS.size
        stronger_match = suggestions.any? do |suggestion|
          !suggestion.household_only? && suggestion.person.name_match_rank != REASONS.size
        end
        return stronger_match ? :surname_only_suppressed : :surname_only_limit
      end

      :suggestion_limit
    end

    private

    attr_reader :record

    def conventional_suggestions
      ranked = ranked_people.limit(MAX_MATCHES).preload(*CensusYears.map { |year| :"census#{year}_records" }).to_a
      supported, surname_only = ranked.partition { |person| person.name_match_rank != REASONS.size }
      matches = supported.presence || surname_only.first(MAX_SURNAME_ONLY_MATCHES)

      matches.map do |person|
        Suggestion.new(person:, reason: REASONS.fetch(person.name_match_rank), household_evidence: nil)
      end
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

    def birth_year_window
      birth_year = matching_birth_year
      (birth_year - AGE_TOLERANCE)..(birth_year + AGE_TOLERANCE) if birth_year
    end

    def eligible_people
      eligible = Person.where(sex: record.sex)
      window = birth_year_window
      window ? eligible.where(birth_year: [nil, window]) : eligible
    end

    def ranked_people(eligible: eligible_people)
      rank = MatchingNames.new(record).rank_sql
      name_ranks = PersonName.where(person_id: eligible.select(:id)).select(:person_id, Arel.sql(rank))
      people = Person.with(name_ranks:)
                     .joins(<<~SQL.squish)
                       INNER JOIN (
                         SELECT person_id, MIN(name_match_rank) AS name_match_rank
                         FROM name_ranks
                         WHERE name_match_rank IS NOT NULL
                         GROUP BY person_id
                       ) best_name ON best_name.person_id = people.id
                     SQL
                     .select('people.*', 'best_name.name_match_rank')
                     .order('best_name.name_match_rank')

      birth_year = matching_birth_year
      people = people.order(Arel.sql('ABS(people.birth_year - ?) ASC NULLS LAST', birth_year)) if birth_year
      people.order(:last_name, :first_name, :middle_name, :id)
    end
  end
end
