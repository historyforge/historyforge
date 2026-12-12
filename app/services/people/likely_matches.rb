# frozen_string_literal: true

module People
  class LikelyMatches
    Suggestion = Data.define(:person, :reason)

    AGE_TOLERANCE = 5
    MAX_MATCHES = 20
    MAX_SURNAME_ONLY_MATCHES = 10

    # Allow a weaker spelling match when the other part of the name agrees.
    SIMILARITY_WITH_MATCHING_NAME = 0.25

    REASONS = {
      1 => 'Same given or middle name and surname',
      2 => 'Known nickname and same surname',
      3 => 'Similar given or middle name and same surname',
      4 => 'Matching given name or nickname and similar surname',
      5 => 'Similar given or middle name and similar surname',
      6 => 'Given name and surname appear reversed',
      7 => 'Same surname only',
    }.freeze

    def self.call(record:)
      new(record:).call
    end

    def initialize(record:, single_census: nil)
      @record = record
      @single_census = single_census
    end

    def call
      return [] if unavailable_reason

      ranked = ranked_people.limit(MAX_MATCHES).preload(*CensusYears.map { |year| :"census#{year}_records" }).to_a
      supported, surname_only = ranked.partition { |person| person.name_match_rank != REASONS.size }
      matches = supported.presence || surname_only.first(MAX_SURNAME_ONLY_MATCHES)

      matches.map { |person| Suggestion.new(person:, reason: REASONS.fetch(person.name_match_rank)) }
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
        return :surname_only_suppressed if suggestions.any? { |suggestion| suggestion.person.name_match_rank != REASONS.size }

        return :surname_only_limit
      end

      :suggestion_limit
    end

    private

    attr_reader :record

    def unavailable_reason
      return :missing_name if record.first_name.blank? || record.last_name.blank?

      @single_census = CensusRecords::OnlyOneCensusYear.call if @single_census.nil?
      :single_census if @single_census
    end

    def given_names
      # A middle initial can be absent or transcribed differently across censuses.
      middle_name = record.middle_name.to_s.downcase
      names = [record.first_name.downcase]
      names << middle_name if middle_name.length > 1
      names.uniq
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
      name_ranks = PersonName.where(person_id: eligible.select(:id)).select(:person_id, Arel.sql(name_rank_sql))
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

    def name_rank_sql
      names = given_names
      nicknames = names.flat_map { |name| Nicknames.matches_for(name, record.sex) }.uniq
      same_surname = 'LOWER(person_names.last_name) = :surname'
      same_given = '(LOWER(person_names.first_name) IN (:names) OR LOWER(person_names.middle_name) IN (:names))'
      known_given = '(LOWER(person_names.first_name) IN (:nicknames) OR LOWER(person_names.middle_name) IN (:nicknames))'
      similar_given = names.map do |name|
        PersonName.sanitize_sql_array(['(person_names.first_name % ? OR person_names.middle_name % ?)', name, name])
      end.join(' OR ')
      similar_given_with_same_surname = names.map do |name|
        PersonName.sanitize_sql_array([
          '(similarity(person_names.first_name, :name) >= :minimum OR similarity(person_names.middle_name, :name) >= :minimum)',
          { name:, minimum: SIMILARITY_WITH_MATCHING_NAME }
        ])
      end.join(' OR ')

      PersonName.sanitize_sql_array([<<~SQL, { names:, nicknames:, surname: record.last_name.downcase, minimum: SIMILARITY_WITH_MATCHING_NAME }])
        CASE
          WHEN #{same_surname} AND #{same_given} THEN 1
          WHEN #{same_surname} AND #{known_given} THEN 2
          WHEN #{same_surname} AND (#{similar_given_with_same_surname}) THEN 3
          WHEN #{known_given} AND similarity(person_names.last_name, :surname) >= :minimum THEN 4
          WHEN person_names.last_name % :surname AND (#{similar_given}) THEN 5
          WHEN LOWER(person_names.first_name) = :surname AND LOWER(person_names.last_name) IN (:names) THEN 6
          WHEN #{same_surname} THEN 7
        END AS name_match_rank
      SQL
    end
  end
end
