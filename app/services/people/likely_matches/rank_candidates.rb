# frozen_string_literal: true

module People
  class LikelyMatches
    # Combines discovery results, then orders them using evidence the reviewer can inspect.
    # Several distinct household anchors can outweigh a stronger name match.
    # Missing ages are neutral. Larger age gaps and visible same-year appearances
    # weigh against a suggestion without removing the candidate.
    class RankCandidates
      MAX_SUGGESTIONS = 30
      NAME_WEIGHT = {
        same_name: 12,
        nickname: 10,
        similar_given_name: 8,
        similar_surname: 7,
        similar_given_name_and_surname: 6,
        reversed_name: 6,
        changed_surname: 7,
        similar_given_name_with_changed_surname: 4,
        surname_only: 1
      }.freeze

      # @param record [CensusRecord] The source row, excluded from competing same-year appearances.
      # @param readable [Proc] Receives a census row and returns whether the reviewer can see it.
      # @param birth_year [Integer, nil] The source year estimate, if available.
      def initialize(record:, readable:, birth_year:)
        @record = record
        @readable = readable
        @birth_year = birth_year
      end

      # @param conventional [Array<Suggestion>] The name-based shortlist.
      # @param household [Array<AssessHouseholdCandidate::Match>] People and evidence found through households.
      # @return [Array<Suggestion>] A capped list with one entry per person, strongest first.
      def call(conventional:, household:)
        candidates = merge(conventional, household)
        return [] if candidates.empty?

        target_appearances = existing_appearances(candidates)
        candidates.map do |candidate|
          candidate.with(
            birth_year_difference: birth_year_difference(candidate.person.birth_year),
            existing_appearances: target_appearances.fetch(candidate.person.id, [])
          )
        end.sort_by { |candidate| order(candidate) }.first(MAX_SUGGESTIONS)
      end

      private

      def merge(conventional, household)
        household_by_id = household.index_by { |match| match.person.id }
        shared = conventional.map do |candidate|
          evidence = household_by_id.delete(candidate.person.id)&.evidence
          candidate.with(household_evidence: evidence)
        end
        shared + household_by_id.values.map do |match|
          Suggestion.new(person: match.person, reason: nil, household_evidence: match.evidence,
                         birth_year_difference: nil, existing_appearances: [])
        end
      end

      def existing_appearances(candidates)
        @record.class.where(person_id: candidates.map { |candidate| candidate.person.id })
               .where.not(id: @record.id).in_census_order.order(:id)
               .select(&@readable).group_by(&:person_id)
      end

      def order(candidate)
        person = candidate.person
        rank = name_rank(candidate)
        name_match = MatchingNames::HOUSEHOLD_RANKS[rank]
        age_gap = candidate.birth_year_difference || candidate.household_evidence&.recorded_birth_year_difference
        existing_appearance = candidate.existing_appearances.any?
        score = NAME_WEIGHT.fetch(name_match, 0) + age_weight(age_gap) + household_weight(candidate.household_evidence, name_match)
        score -= 2 if existing_appearance

        [-score, rank || Float::INFINITY, age_gap || Float::INFINITY, person.last_name.to_s,
         person.first_name.to_s, person.middle_name.nil? ? 1 : 0, person.middle_name.to_s, person.id]
      end

      def name_rank(candidate)
        household_rank = candidate.household_evidence&.name_rank
        return household_rank if household_rank
        return if candidate.household_only?

        rank = candidate.person.name_match_rank
        rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK ? MatchingNames::HOUSEHOLD_SURNAME_ONLY_RANK : rank
      end

      def age_weight(gap)
        case gap
        when 0..2 then 2
        when 3..AGE_TOLERANCE then 1
        when 6..10 then -2
        when 11.. then -4
        else 0
        end
      end

      def household_weight(evidence, name_match)
        return 0 unless evidence&.corroborated

        # A household path with surname-only or weaker name evidence can explain a
        # suggestion, but cannot give it the same boost as an independent name match.
        return 2 if name_match.nil? || name_match == :surname_only

        case evidence.connections.size
        when 1 then 2
        when 2 then 6
        else 7
        end
      end

      def birth_year_difference(year)
        (@birth_year - year).abs if @birth_year && year
      end
    end
  end
end
