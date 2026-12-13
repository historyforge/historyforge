# frozen_string_literal: true

module People
  class LikelyMatches
    # Combines discovery results, then orders them using evidence the reviewer can inspect.
    # Several distinct household anchors can outweigh a stronger name match.
    # Missing ages are neutral. Larger age gaps and visible same-year appearances
    # weigh against a suggestion without removing the candidate. A visible
    # same-year appearance also cancels the uncommon-name bonus.
    class RankCandidates
      Result = Data.define(:suggestions, :exclusions)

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
      # @param distinctive [Array<Suggestion>] People who qualified through the adaptive age window.
      # @param rarity [Hash{Integer => NameRarity::Evidence}] Uncommon name evidence keyed by person ID.
      # @return [Result] A capped list with one entry per person, strongest first,
      #   and the documentary reasons for excluding otherwise eligible candidates.
      def call(conventional:, household:, distinctive:, rarity:)
        candidates = merge(conventional, household, distinctive)
        return Result.new(suggestions: [], exclusions: {}) if candidates.empty?

        target_appearances = existing_appearances(candidates)
        exclusions = rarity_exclusions(candidates, target_appearances)
        suggestions = candidates.reject { |candidate| exclusions.key?(candidate.person.id) }.map do |candidate|
          id = candidate.person.id
          with_evidence(candidate, target_appearances.fetch(id, []), rarity[id])
        end.sort_by { |candidate| order(candidate) }.first(MAX_SUGGESTIONS)
        Result.new(suggestions:, exclusions:)
      end

      private

      def rarity_exclusions(candidates, target_appearances)
        surname_candidates = []
        exclusions = {}
        candidates.each do |candidate|
          next unless candidate.adaptive_age_match && candidate.reason.nil? && !candidate.household_evidence&.corroborated

          id = candidate.person.id
          if same_census_conflict?(target_appearances.fetch(id, []))
            exclusions[id] = :conflicting_same_census_appearance
          elsif candidate.name_rarity.kind == :full_name
            surname_candidates << id
          end
        end
        context = SurnameContext.new(record: @record, readable: @readable, birth_year: @birth_year)
        context.needing_corroboration(surname_candidates).each { |id| exclusions[id] = :surname_context_needs_corroboration }
        exclusions
      end

      def same_census_conflict?(appearances)
        return false if @record.locality_id.nil? || @birth_year.nil?

        appearances.any? do |appearance|
          next false if appearance.locality_id.nil? || appearance.locality_id == @record.locality_id

          gap = birth_year_difference(appearance.implied_birth_year)
          gap && gap > AGE_TOLERANCE
        end
      end

      def with_evidence(candidate, appearances, rarity)
        gap = birth_year_difference(candidate.person.birth_year)
        candidate.with(
          birth_year_difference: gap, name_rarity: supported_rarity(candidate.person, rarity, gap),
          existing_appearances: appearances
        )
      end

      def merge(conventional, household, distinctive)
        candidates = distinctive.index_by { |candidate| candidate.person.id }
        conventional.each do |candidate|
          id = candidate.person.id
          candidates[id] = candidate.with(adaptive_age_match: candidates.key?(id))
        end
        household.each do |match|
          id = match.person.id
          candidate = candidates[id] || Suggestion.new(person: match.person)
          candidates[id] = candidate.with(household_evidence: match.evidence)
        end
        candidates.values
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
        score += 1 if candidate.name_rarity && !existing_appearance
        score -= 2 if existing_appearance

        [-score, rank || Float::INFINITY, age_gap || Float::INFINITY, person.last_name.to_s,
         person.first_name.to_s, person.middle_name.nil? ? 1 : 0, person.middle_name.to_s, person.id]
      end

      def name_rank(candidate)
        ranks = [candidate.household_evidence&.name_rank, candidate.name_rarity&.name_rank]
        ranks << conventional_name_rank(candidate.person) if candidate.reason
        ranks.compact.min
      end

      def conventional_name_rank(person)
        rank = person.name_match_rank
        rank == MatchingNames::CONVENTIONAL_SURNAME_ONLY_RANK ? MatchingNames::HOUSEHOLD_SURNAME_ONLY_RANK : rank
      end

      def supported_rarity(person, evidence, gap)
        return unless evidence && DistinctiveMatches.chronology_allows?(person, @record.year)

        evidence if gap.nil? || person.is_birth_year_estimated? || gap <= DistinctiveMatches.age_tolerance(person, evidence)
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
