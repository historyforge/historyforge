# frozen_string_literal: true

module People
  class LikelyMatches
    # Checks whether an uncommon full-name match needs corroboration because the
    # same surname occurs in different documented family roles.
    class SurnameContext
      using NameCleaning

      SPOUSE_ROLES = %w[wife husband spouse].freeze
      CHILD_ROLES = %w[daughter son child stepdaughter stepson stepchild].freeze
      SINGLE_STATUSES = ['s', 'nev', 'single', 'never married'].freeze

      # @param record [CensusRecord] The source appearance.
      # @param readable [Proc] Returns whether a census row is visible to the reviewer.
      # @param birth_year [Integer] The year implied by the source age.
      def initialize(record:, readable:, birth_year:)
        @record = record
        @readable = readable
        @birth_year = birth_year
        @surname = surname(record)
      end

      # @param candidate_ids [Array<Integer>] People suggested solely by the wider full-name window.
      # @return [Array<Integer>] Candidates whose visible surname evidence comes
      #   only from an unmarried child role while the source shares the surname with a spouse.
      def needing_corroboration(candidate_ids)
        return [] if candidate_ids.empty? || !spouse_surname?

        visible_appearances(candidate_ids).filter_map do |id, appearances|
          same_surname = appearances.select { |appearance| surname(appearance) == @surname }
          next if same_surname.empty? || !same_surname.all? { |appearance| unmarried_child?(appearance) }
          next if appearances.any? { |appearance| compatible_age?(appearance) }

          id
        end
      end

      private

      def spouse_surname?
        return false unless SPOUSE_ROLES.include?(role(@record))
        return false if @record.family_id.blank? || @record.locality_id.blank?

        head = CensusHousehold.call(record: @record, readable: @readable).head
        head && surname(head) == @surname
      end

      def visible_appearances(candidate_ids)
        CensusYears::YEARS.flat_map do |year|
          CensusRecord.for_year(year).where(person_id: candidate_ids).select(&@readable)
        end.group_by(&:person_id)
      end

      def compatible_age?(appearance)
        year = appearance.implied_birth_year
        year && (@birth_year - year).abs <= AGE_TOLERANCE
      end

      def unmarried_child?(appearance)
        status = appearance.try(:marital_status).to_s.squish.downcase
        CHILD_ROLES.include?(role(appearance)) && SINGLE_STATUSES.include?(status)
      end

      def surname(record)
        record.last_name.to_s.clean.downcase
      end

      def role(record)
        record.try(:relation_to_head).to_s.squish.downcase
      end
    end
  end
end
