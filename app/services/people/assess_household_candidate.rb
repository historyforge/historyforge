# frozen_string_literal: true

module People
  # Assesses one person's evidence from the households that connect them to a census row.
  class AssessHouseholdCandidate
    Connection = Data.define(:anchor, :appearance)
    Evidence = Data.define(:connections, :reasons, :birth_year_difference, :recorded_birth_year_difference)
    Match = Data.define(:person, :evidence, :order)
    Comparison = Data.define(:appearance, :age_difference, :same_birthplace, :same_family_role) do
      def order
        [same_birthplace ? 0 : 1, same_family_role ? 0 : 1, age_difference || Float::INFINITY]
      end
    end

    FAMILY_ROLES = %w[head wife husband spouse son daughter child mother father brother sister grandson granddaughter].freeze
    NAME_REASONS = LikelyMatches::REASONS.merge(
      7 => 'Matching given name, middle name, or nickname with a different surname',
      8 => 'Similar given or middle name with a different surname',
      9 => 'Same surname only'
    ).freeze

    def initialize(record:, birth_year:)
      @birth_year = birth_year
      @surname = normalize(record.last_name)
      @birthplace = normalize(record.pob).presence
      @birthplace = nil if %w[? unknown un un.].include?(@birthplace)
      relation = normalize(record.try(:relation_to_head))
      @family_role = relation if FAMILY_ROLES.include?(relation)
    end

    def call(person:, paths:, rank:)
      estimate_difference = birth_year_difference(person.birth_year)
      name_match = MatchingNames::HOUSEHOLD_RANKS[rank]
      shared_members = paths.values.flat_map(&:keys).uniq.size
      comparisons = paths.keys.map { |appearance| compare(appearance) }.sort_by do |comparison|
        [*comparison.order, comparison.appearance.year, comparison.appearance.id]
      end
      best = comparisons.find { |comparison| eligible?(name_match, comparison, estimate_difference, shared_members) }
      return unless best

      connections = distinct_connections(paths, [best, *comparisons].uniq)
      evidence = Evidence.new(connections:, reasons: reasons(rank, name_match, best),
                              birth_year_difference: estimate_difference, recorded_birth_year_difference: best.age_difference)
      order = [rank || Float::INFINITY, -shared_members, *best.order, person.last_name.to_s, person.first_name.to_s, person.id]
      Match.new(person:, evidence:, order:)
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

    def reasons(rank, name_match, comparison)
      reasons = [NAME_REASONS[rank]].compact
      surname_explained = %i[changed_surname similar_given_name_with_changed_surname].include?(name_match)
      if !surname_explained && @surname != normalize(comparison.appearance.last_name)
        reasons << 'Different surname on the linked census record'
      end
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
