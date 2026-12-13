# frozen_string_literal: true

module People
  class LikelyMatches
    # Measures how many existing people share the source name anywhere in this installation.
    # Exact given or whole middle names are counted without pooling nicknames.
    # Each identity counts once, including when several stored variants match.
    class NameRarity
      using NameCleaning

      UNCOMMON_LIMIT = 3
      SIMILAR_SURNAME = 0.5

      Evidence = Data.define(:kind, :person_count) do
        # @return [Integer] Rank of the underlying name agreement in the unified matcher.
        def name_rank
          name_match = kind == :full_name ? :same_name : :similar_surname
          MatchingNames::HOUSEHOLD_RANKS.key(name_match)
        end

        # @return [String] Explanation shown when the name opened the wider age window.
        def reason
          kind == :full_name ? 'Uncommon full-name match' : 'Distinctive given name and similar surname'
        end
      end

      Result = Data.define(:full_name_frequency, :evidence)

      # @param record [CensusRecord] Source of the given name and surname to look up.
      def initialize(record:)
        first = record.first_name.to_s.clean.downcase
        middle = record.middle_name.to_s.clean.downcase
        @given_names = [first, (middle if middle.length > 1)].compact_blank.uniq
        @surname = record.last_name.to_s.clean.downcase
        terms = @given_names.map { |name| index_term(name) }
        @given_terms = terms if terms.present? && terms.none?(&:nil?)
        @surname_term = index_term(@surname)
      end

      # @return [Result] Full-name frequency, capped at one above the uncommon
      #   limit, and the best uncommon name evidence per person ID. The frequency
      #   is nil when the source name cannot support an indexed lookup.
      def call
        return Result.new(full_name_frequency: nil, evidence: {}) if unindexable_name?

        exact_ids = distinct_people(exact_full_name_scope)
        frequency = exact_ids.size
        return Result.new(full_name_frequency: frequency, evidence: {}) if frequency > UNCOMMON_LIMIT

        evidence = exact_ids.index_with { Evidence.new(kind: :full_name, person_count: frequency) }
        given_name_candidates(evidence)
        Result.new(full_name_frequency: frequency, evidence:)
      end

      private

      def unindexable_name?
        # At least one name needs a literal trigram for a selective index lookup.
        @given_names.empty? || @surname.blank? || !(@given_terms || @surname_term)
      end

      def exact_full_name_scope
        scope = given_name_scope.where('LOWER(person_names.last_name) = ?', @surname)
        @surname_term ? scope.where('person_names.searchable_name ILIKE ?', contains(@surname_term)) : scope
      end

      def given_name_scope
        scope = PersonName.where(<<~SQL.squish, names: @given_names, punctuation: '.’', replacements: " '", spaces: '[[:space:]]+')
          LOWER(person_names.first_name) IN (:names)
          OR LOWER(BTRIM(REGEXP_REPLACE(
            TRANSLATE(person_names.middle_name, :punctuation, :replacements), :spaces, ' ', 'g'
          ))) IN (:names)
        SQL
        @given_terms ? scope.where('person_names.searchable_name ILIKE ANY (ARRAY[?])', @given_terms.map { |term| contains(term) }) : scope
      end

      def distinct_people(scope)
        scope.distinct.limit(UNCOMMON_LIMIT + 1).pluck(:person_id)
      end

      def given_name_candidates(evidence)
        return unless @given_terms

        scope = given_name_scope
        given_ids = distinct_people(scope)
        return if given_ids.empty? || given_ids.size > UNCOMMON_LIMIT

        possible_variants = given_ids - evidence.keys
        return if possible_variants.empty?

        scope.where(person_id: possible_variants)
             .where('similarity(person_names.last_name, ?) >= ?', @surname, SIMILAR_SURNAME)
             .distinct.pluck(:person_id).each do |person_id|
          evidence[person_id] = Evidence.new(kind: :given_name, person_count: given_ids.size)
        end
      end

      def contains(name)
        "%#{PersonName.sanitize_sql_like(name)}%"
      end

      def index_term(name)
        name.scan(/[[:alnum:]]{3,}/).max_by(&:length)
      end
    end
  end
end
