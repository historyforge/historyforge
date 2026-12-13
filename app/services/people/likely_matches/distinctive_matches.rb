# frozen_string_literal: true

module People
  class LikelyMatches
    # Finds people outside the conventional age window using uncommon name evidence.
    class DistinctiveMatches
      FULL_NAME_TOLERANCE = 15
      GIVEN_NAME_TOLERANCE = 8
      MAX_CENSUS_AGE = 120

      # @param person [Person] A candidate whose documented chronology is being checked.
      # @param year [Integer] Source census year.
      # @return [Boolean] Whether known dates allow the candidate to appear in the census.
      def self.chronology_allows?(person, year)
        plausible_age = person.birth_year.nil? || (0..MAX_CENSUS_AGE).cover?(year - person.birth_year)
        plausible_age && (person.death_year.nil? || person.death_year >= year)
      end

      # @param record [CensusRecord] The source appearance.
      # @param birth_year [Integer, nil] Source birth year implied by the census.
      def initialize(record:, birth_year:)
        @record = record
        @birth_year = birth_year
      end

      # @param rarity [Hash{Integer => NameRarity::Evidence}] Uncommon name evidence keyed by person ID.
      # @return [Array<Suggestion>] Candidates with estimated birth years outside
      #   the ordinary window but within the narrower limits for their name evidence.
      def call(rarity:)
        return [] if rarity.empty? || !@birth_year || !(0..MAX_CENSUS_AGE).cover?(@record.year - @birth_year)

        window = (@birth_year - FULL_NAME_TOLERANCE)..(@birth_year + FULL_NAME_TOLERANCE)
        conventional_window = (@birth_year - AGE_TOLERANCE)..(@birth_year + AGE_TOLERANCE)
        Person.where(id: rarity.keys, sex: @record.sex, is_birth_year_estimated: true, birth_year: window)
              .where.not(birth_year: conventional_window).filter_map do |person|
          evidence = rarity.fetch(person.id)
          tolerance = evidence.kind == :full_name ? FULL_NAME_TOLERANCE : GIVEN_NAME_TOLERANCE
          next if (@birth_year - person.birth_year).abs > tolerance
          next unless self.class.chronology_allows?(person, @record.year)

          Suggestion.new(person:, name_rarity: evidence, adaptive_age_match: true)
        end
      end
    end
  end
end
