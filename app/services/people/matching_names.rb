# frozen_string_literal: true

module People
  class MatchingNames
    # Allow a weaker spelling match when the other part of the name agrees.
    SIMILARITY_WITH_MATCHING_NAME = 0.25

    def initialize(record)
      @record = record
    end

    def rank_sql(household: false)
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
                            WHEN #{same_surname} THEN 9
                          SQL
                        else
                          "WHEN #{same_surname} THEN 7"
                        end

      PersonName.sanitize_sql_array([<<~SQL, { names:, nicknames:, surname: record.last_name.downcase, minimum: SIMILARITY_WITH_MATCHING_NAME }])
        CASE
          WHEN #{same_surname} AND #{same_given} THEN 1
          WHEN #{same_surname} AND #{known_given} THEN 2
          WHEN #{same_surname} AND (#{similar_given_with_same_surname}) THEN 3
          WHEN #{known_given} AND similarity(person_names.last_name, :surname) >= :minimum THEN 4
          WHEN person_names.last_name % :surname AND (#{similar_given}) THEN 5
          WHEN LOWER(person_names.first_name) = :surname AND LOWER(person_names.last_name) IN (:names) THEN 6
          #{household_ranks}
        END AS name_match_rank
      SQL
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
