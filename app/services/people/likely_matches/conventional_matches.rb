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
          Suggestion.new(person:, reason: MatchingNames::CONVENTIONAL_REASONS.fetch(person.name_match_rank))
        end
      end

      # @param person [Person] A person absent from the suggestions.
      # @param suggestions [Array<Suggestion>] The matcher's returned list, which may include household results.
      # @return [Symbol] Why conventional discovery did not produce a displayed suggestion.
      def exclusion_reason(person:, suggestions:)
        return :sex_mismatch unless person.sex == record.sex

        window = birth_year_window
        return :birth_year_outside_window if person.birth_year && window && !window.cover?(person.birth_year)

        rank = name_rank_expression
        name_rank = matching_people(eligible_people.where(id: person.id), rank).pick(rank.minimum)
        return :no_matching_name unless name_rank
        if name_rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK
          stronger_match = suggestions.any? do |suggestion|
            suggestion.reason && suggestion.person.name_match_rank != MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK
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

      def ranked_people
        rank = name_rank_expression
        best_rank = rank.minimum
        people = matching_people(eligible_people, rank)
                 .select('people.*', best_rank.as('name_match_rank'))
                 .order('name_match_rank ASC')

        people = people.order(Arel.sql('ABS(people.birth_year - ?) ASC NULLS LAST', birth_year)) if birth_year
        people.order(:last_name, :first_name, :middle_name, :id)
      end

      def name_rank_expression
        Arel.sql(MatchingNames.new(record).rank_expression)
      end

      # Filter unmatched names before grouping. Keeping the person in the join
      # lets PostgreSQL rank their best name without joining the people table again.
      def matching_people(eligible, rank)
        eligible.joins(:names).where(rank.not_eq(nil)).group(Person.arel_table[:id])
      end
    end
  end
end
