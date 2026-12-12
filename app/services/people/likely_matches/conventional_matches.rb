# frozen_string_literal: true

module People
  class LikelyMatches
    # Shortlists same-sex people by stored names and the conventional birth-year window.
    class ConventionalMatches
      MAX_MATCHES = 20
      MAX_SURNAME_ONLY_MATCHES = 10

      # @param record [CensusRecord] The source row with a given name and surname.
      # @param birth_year [Integer, nil] The source year estimate, if available.
      def initialize(record:, birth_year:)
        @record = record
        @birth_year = birth_year
      end

      # @param limit [Integer] Maximum candidates to read before applying the surname-only fallback.
      # @return [Array<Suggestion>] Name-based suggestions. Surname-only results
      #   are offered only when stronger name evidence is unavailable.
      def call(limit: MAX_MATCHES)
        ranked = ranked_people.limit(limit)
        supported, surname_only = ranked.partition { |person| person.name_match_rank != MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK }
        matches = supported.presence || surname_only.first(MAX_SURNAME_ONLY_MATCHES)

        matches.map do |person|
          Suggestion.new(person:, reason: MatchingNames::CONVENTIONAL_REASONS.fetch(person.name_match_rank),
                         household_evidence: nil, birth_year_difference: nil, existing_appearances: [])
        end
      end

      # @param person [Person] A person absent from the suggestions.
      # @param suggestions [Array<Suggestion>] The matcher's returned list, which may include household results.
      # @return [Symbol] Why conventional discovery did not produce a displayed suggestion.
      def exclusion_reason(person:, suggestions:)
        return :sex_mismatch unless person.sex == record.sex

        window = birth_year_window
        return :birth_year_outside_window if person.birth_year && window && !window.cover?(person.birth_year)

        name_rank = ranked_people(eligible: eligible_people.where(id: person.id)).pick('best_name.name_match_rank')
        return :no_matching_name unless name_rank
        if name_rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK
          stronger_match = suggestions.any? do |suggestion|
            !suggestion.household_only? && suggestion.person.name_match_rank != MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK
          end
          return stronger_match ? :surname_only_suppressed : :surname_only_limit
        end

        :suggestion_limit
      end

      private

      attr_reader :record, :birth_year

      def birth_year_window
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

        people = people.order(Arel.sql('ABS(people.birth_year - ?) ASC NULLS LAST', birth_year)) if birth_year
        people.order(:last_name, :first_name, :middle_name, :id)
      end
    end
  end
end
