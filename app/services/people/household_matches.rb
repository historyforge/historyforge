# frozen_string_literal: true

module People
  class HouseholdMatches
    Connection = Data.define(:anchor, :appearance)
    Evidence = Data.define(:connections, :reasons, :birth_year_difference, :recorded_birth_year_difference)
    Match = Data.define(:person, :evidence, :order)
    Comparison = Data.define(:appearance, :age_difference, :same_birthplace, :same_family_role)

    MAX_MATCHES = 10
    MAX_HOUSEHOLD_SIZE = 100
    FAMILY_ROLES = ['head', 'wife', 'husband', 'spouse', 'son', 'daughter', 'child', 'mother', 'father',
                    'brother', 'sister', 'grandson', 'granddaughter'].freeze
    NAME_REASONS = LikelyMatches::REASONS.merge(
      7 => 'Matching given name, middle name, or nickname with a different surname',
      8 => 'Similar given or middle name with a different surname',
      9 => 'Same surname only'
    ).freeze

    def initialize(record:, readable:, birth_year:)
      @record = record
      @readable = readable
      @birth_year = birth_year
    end

    def call
      return [] if @record.family_id.blank? || @record.locality_id.blank? || !@readable.call(@record)

      anchors = CensusHousehold.call(record: @record, readable: @readable).members
      return [] if anchors.size >= MAX_HOUSEHOLD_SIZE

      anchor_ids = anchors.filter_map(&:person_id).uniq - [@record.person_id]
      return [] if anchor_ids.empty?

      paths = candidate_paths(anchor_ids)
      return [] if paths.empty?

      people = Person.where(id: paths.keys, sex: @record.sex)
      name_ranks = name_ranks(people, paths)
      people.filter_map { |person| assess(person, paths.fetch(person.id), name_ranks[person.id]) }.sort_by(&:order)
    end

    private

    def candidate_paths(anchor_ids)
      paths = Hash.new { |people, id| people[id] = {} }
      appearances = (CensusYears::YEARS - [@record.year]).flat_map do |year|
        CensusRecord.for_year(year).where(person_id: anchor_ids).in_census_order.order(:id).select(&@readable)
      end

      CensusHousehold.each_group(records: appearances, readable: @readable) do |anchors, members|
        next if members.size > MAX_HOUSEHOLD_SIZE

        members.each do |appearance|
          id = appearance.person_id
          next if id.nil? || appearance.sex != @record.sex || anchor_ids.include?(id)

          connections = paths[id][appearance] ||= {}
          anchors.each { |anchor| connections[anchor.person_id] ||= anchor }
        end
      end
      paths
    end

    def name_ranks(people, paths)
      ids = people.select(:id)
      names = [
        PersonName.where(person_id: ids).select(:person_id, :first_name, :middle_name, :last_name),
        people.select('id AS person_id', :first_name, :middle_name, :last_name)
      ]
      appearances = paths.values.flat_map(&:keys).group_by(&:class)
      appearances.each do |model, rows|
        names << model.where(id: rows.map(&:id)).select(:person_id, :first_name, :middle_name, :last_name)
      end
      rank = MatchingNames.new(@record).rank_sql(household: true)
      ranked = PersonName.from("(#{names.map(&:to_sql).join(' UNION ALL ')}) person_names")
                         .select(:person_id, Arel.sql(rank))
      PersonName.from(ranked, :ranked_names).group('ranked_names.person_id')
                .pluck('ranked_names.person_id', Arel.sql('MIN(ranked_names.name_match_rank)')).to_h
    end

    def assess(person, paths, rank)
      estimate_difference = difference(person.birth_year)
      comparisons = paths.keys.map { |appearance| compare(appearance) }
      anchor_count = paths.values.flat_map(&:keys).uniq.size
      ordered = comparisons.sort_by { |comparison| appearance_order(comparison) }
      best = ordered.find { |comparison| eligible?(rank, comparison, estimate_difference, anchor_count) }
      return unless best

      ordered_appearances = [best.appearance, *ordered.map(&:appearance)].uniq
      connections = ordered_appearances.flat_map do |appearance|
        paths.fetch(appearance).values.map { |anchor| Connection.new(anchor:, appearance:) }
      end.uniq { |connection| connection.anchor.person_id }

      same_surname = normalized(@record.last_name) == normalized(best.appearance.last_name)
      reasons = [NAME_REASONS[rank]].compact
      reasons << 'Different surname on the linked census record' unless same_surname || [7, 8].include?(rank)
      reasons << 'Same recorded birthplace' if best.same_birthplace
      reasons << 'Same family relationship to the household head' if best.same_family_role
      evidence = Evidence.new(connections:, reasons:, birth_year_difference: estimate_difference,
                              recorded_birth_year_difference: best.age_difference)
      order = [rank || 10, -connections.size, *appearance_order(best).first(3),
               person.last_name.to_s, person.first_name.to_s, person.id]
      Match.new(person:, evidence:, order:)
    end

    def compare(appearance)
      birthplace = normalized(@record.pob)
      known_birthplace = birthplace.present? && !%w[? unknown un un.].include?(birthplace)
      role = normalized(@record.try(:relation_to_head))
      Comparison.new(appearance:, age_difference: difference(appearance.implied_birth_year),
                     same_birthplace: known_birthplace && birthplace == normalized(appearance.pob),
                     same_family_role: FAMILY_ROLES.include?(role) && role == normalized(appearance.try(:relation_to_head)))
    end

    def eligible?(rank, comparison, estimate_difference, anchor_count)
      # A convincing name can withstand a substantial age discrepancy.
      return true if [1, 2, 3, 4, 6].include?(rank)

      age_agrees = (comparison.age_difference || estimate_difference || Float::INFINITY) <= LikelyMatches::AGE_TOLERANCE
      return false unless age_agrees
      return true if rank == 7
      return comparison.same_birthplace || comparison.same_family_role || anchor_count > 1 if [5, 8].include?(rank)

      comparison.same_birthplace && comparison.same_family_role && (rank == 9 || anchor_count > 1)
    end

    def appearance_order(comparison)
      [comparison.same_birthplace ? 0 : 1, comparison.same_family_role ? 0 : 1,
       comparison.age_difference || Float::INFINITY, comparison.appearance.year, comparison.appearance.id]
    end

    def difference(year)
      (@birth_year - year).abs if @birth_year && year
    end

    def normalized(value)
      value.to_s.squish.downcase
    end
  end
end
