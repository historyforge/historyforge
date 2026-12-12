# frozen_string_literal: true

module People
  class LikelyMatches
    # Assesses one person's evidence from the households that connect them to a census row.
    class AssessHouseholdCandidate
      # Two records in the same other-year household. The anchor's person also
      # appears in the source household. The appearance identifies the candidate.
      Connection = Data.define(:anchor, :appearance)

      # Evidence for the reviewer and ranker. Connections contain each anchor
      # person once. Corroborated means a household path independently qualifies
      # the candidate for consideration. The recorded gap comes from the selected census appearance.
      Evidence = Data.define(:connections, :reasons, :name_rank, :recorded_birth_year_difference, :surname_differs, :corroborated)
      Match = Data.define(:person, :evidence)
      Comparison = Data.define(:appearance, :age_difference, :same_birthplace, :same_family_role) do
        # @return [Array<Numeric>] Sort key favoring matching birthplace, family role, then closest known age.
        def order
          [same_birthplace ? 0 : 1, same_family_role ? 0 : 1, age_difference || Float::INFINITY]
        end
      end

      FAMILY_ROLES = %w[head wife husband spouse son daughter child mother father brother sister grandson granddaughter].freeze

      # @param record [CensusRecord] The source row whose birthplace and family role are used for comparison.
      # @param birth_year [Integer, nil] The source year estimate, if available.
      def initialize(record:, birth_year:)
        @birth_year = birth_year
        @surname = normalize(record.last_name)
        @birthplace = normalize(record.pob).presence
        @birthplace = nil if %w[? unknown un un.].include?(@birthplace)
        relation = normalize(record.try(:relation_to_head))
        @family_role = relation if FAMILY_ROLES.include?(relation)
      end

      # @param person [Person] The candidate represented by the census appearances.
      # @param paths [Hash{CensusRecord => Hash{Integer => CensusRecord}}] Each
      #   candidate appearance mapped to connecting census rows keyed by anchor person ID.
      # @param rank [Integer, nil] The best household name rank, if any name comparison matched.
      # @param conventional [Boolean] Whether the name shortlist already includes this candidate.
      # @return [Match, nil] The candidate and usable evidence, or nil when household
      #   evidence is insufficient and the person is absent from the name shortlist.
      def call(person:, paths:, rank:, conventional:)
        estimate_difference = birth_year_difference(person.birth_year)
        name_match = MatchingNames::HOUSEHOLD_RANKS[rank]
        shared_members = paths.values.flat_map(&:keys).uniq.size
        comparisons = paths.keys.map { |appearance| compare(appearance) }.sort_by do |comparison|
          [*comparison.order, comparison.appearance.year, comparison.appearance.id]
        end
        corroborating = comparisons.find { |comparison| eligible?(name_match, comparison, estimate_difference, shared_members) }
        return unless corroborating || conventional

        best = corroborating || comparisons.first
        connections = distinct_connections(paths, [best, *comparisons].uniq)
        evidence = Evidence.new(connections:, reasons: reasons(rank, best), name_rank: rank,
                                recorded_birth_year_difference: best.age_difference,
                                surname_differs: @surname != normalize(best.appearance.last_name), corroborated: corroborating.present?)
        Match.new(person:, evidence:)
      end

      private

      def eligible?(name_match, comparison, estimate_difference, shared_members)
        age_difference = comparison.age_difference || estimate_difference
        age_agrees = age_difference && age_difference <= LikelyMatches::AGE_TOLERANCE
        birthplace_agrees = comparison.same_birthplace
        relationship_agrees = comparison.same_family_role
        multiple_members = shared_members > 1

        case name_match
        when :same_name, :nickname, :similar_given_name, :similar_surname, :reversed_name
          true
        when :changed_surname
          age_agrees
        when :similar_given_name_and_surname, :similar_given_name_with_changed_surname
          age_agrees && (birthplace_agrees || relationship_agrees || multiple_members)
        when :surname_only
          age_agrees && birthplace_agrees && relationship_agrees
        else
          age_agrees && birthplace_agrees && relationship_agrees && multiple_members
        end
      end

      def compare(appearance)
        Comparison.new(
          appearance:,
          age_difference: birth_year_difference(appearance.implied_birth_year),
          same_birthplace: @birthplace && @birthplace == normalize(appearance.pob),
          same_family_role: @family_role && @family_role == normalize(appearance.try(:relation_to_head))
        )
      end

      def distinct_connections(paths, comparisons)
        comparisons.flat_map do |comparison|
          appearance = comparison.appearance
          paths.fetch(appearance).values.map { |anchor| Connection.new(anchor:, appearance:) }
        end.uniq { |connection| connection.anchor.person_id }
      end

      def reasons(rank, comparison)
        reasons = [MatchingNames::HOUSEHOLD_REASONS[rank]].compact
        reasons << 'Same recorded birthplace' if comparison.same_birthplace
        reasons << 'Same family relationship to the household head' if comparison.same_family_role
        reasons
      end

      def birth_year_difference(year)
        (@birth_year - year).abs if @birth_year && year
      end

      def normalize(value)
        value.to_s.squish.downcase
      end
    end
  end
end
