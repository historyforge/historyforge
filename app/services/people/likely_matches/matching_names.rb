# frozen_string_literal: true

module People
  class LikelyMatches
    # Builds the shared PostgreSQL name comparison used for conventional and household discovery.
    class MatchingNames
      # Allow a weaker spelling match when the other part of the name agrees.
      SIMILARITY_WITH_MATCHING_NAME = 0.25

      HOUSEHOLD_RANKS = {
        1 => :same_name,
        2 => :nickname,
        3 => :similar_given_name,
        4 => :similar_surname,
        5 => :similar_given_name_and_surname,
        6 => :reversed_name,
        7 => :changed_surname,
        8 => :similar_given_name_with_changed_surname,
        9 => :surname_only
      }.freeze

      CONVENTIONAL_REASONS = {
        1 => 'Same given or middle name and surname',
        2 => 'Known nickname and same surname',
        3 => 'Similar given or middle name and same surname',
        4 => 'Matching given name or nickname and similar surname',
        5 => 'Similar given or middle name and similar surname',
        6 => 'Given name and surname appear reversed',
        7 => 'Same surname only',
      }.freeze

      CONVENTIONAL_SURNAME_ONLY_RANK = 7
      HOUSEHOLD_SURNAME_ONLY_RANK = 9
      # Surname alone contributes to ranking without adding a label to household evidence.
      HOUSEHOLD_REASONS = CONVENTIONAL_REASONS.merge(
        7 => 'Matching given or middle name or nickname',
        8 => 'Similar given or middle name'
      ).freeze

      # @param record [CensusRecord] The source row with a given name and surname.
      def initialize(record)
        @record = record
      end

      # @param household [Boolean] Include comparisons for given names when surnames differ.
      # @return [String] A SQL expression aliased as name_match_rank. It expects
      #   name columns under the person_names alias and returns NULL for no match.
      def rank_sql(household: false)
        "#{rank_expression(household:)} AS name_match_rank"
      end

      # @param household [Boolean] Include comparisons for given names when surnames differ.
      # @return [String] The unaliased SQL rank for use in predicates and aggregates.
      def rank_expression(household: false)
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

        household_ranks = if household
                            <<~SQL
                              WHEN #{same_given} OR #{known_given} THEN 7
                              WHEN (#{similar_given}) THEN 8
                              WHEN #{same_surname} THEN #{HOUSEHOLD_SURNAME_ONLY_RANK}
                            SQL
                          else
                            "WHEN #{same_surname} THEN #{CONVENTIONAL_SURNAME_ONLY_RANK}"
                          end

        PersonName.sanitize_sql_array([<<~SQL, { names:, nicknames:, surname: record.last_name.downcase, minimum: SIMILARITY_WITH_MATCHING_NAME }]).strip
          CASE
            WHEN #{same_surname} AND #{same_given} THEN 1
            WHEN #{same_surname} AND #{known_given} THEN 2
            WHEN #{same_surname} AND (#{similar_given_with_same_surname}) THEN 3
            WHEN #{known_given} AND similarity(person_names.last_name, :surname) >= :minimum THEN 4
            WHEN person_names.last_name % :surname AND (#{similar_given}) THEN 5
            WHEN LOWER(person_names.first_name) = :surname AND LOWER(person_names.last_name) IN (:names) THEN 6
            #{household_ranks}
          END
        SQL
      end

      # @param people [ActiveRecord::Relation] Eligible people whose primary and variant names are compared.
      # @param appearances [Array<CensusRecord>] Visible census appearances that supplied the household paths.
      # @return [Hash{Integer => Integer, nil}] The best household name rank by person ID.
      #   A nil value indicates no matching name.
      def household_ranks(people:, appearances:)
        ids = people.select(:id)
        names = [
          PersonName.where(person_id: ids).select(:person_id, :first_name, :middle_name, :last_name),
          people.select('id AS person_id', :first_name, :middle_name, :last_name)
        ]
        appearances.group_by(&:class).each do |model, rows|
          names << model.where(id: rows.map(&:id)).select(:person_id, :first_name, :middle_name, :last_name)
        end
        rank = rank_sql(household: true)
        ranked = PersonName.with(candidate_names: names)
                           .from('candidate_names AS person_names')
                           .select(:person_id, Arel.sql(rank))
        PersonName.from(ranked, :ranked_names).group('ranked_names.person_id')
                  .pluck('ranked_names.person_id', Arel.sql('MIN(ranked_names.name_match_rank)')).to_h
      end

      private

      attr_reader :record

      def given_names
        # A middle initial can be absent or transcribed differently across censuses.
        middle_name = record.middle_name.to_s.downcase
        names = [record.first_name.downcase]
        names << middle_name if middle_name.length > 1
        names.uniq
      end
    end
  end
end
