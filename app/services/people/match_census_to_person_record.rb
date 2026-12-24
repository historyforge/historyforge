# frozen_string_literal: true

module People
  # Links an unlinked Census row to the strongest existing match or generates a Person.
  class MatchCensusToPersonRecord
    MATCH_FIELDS = %i[race building_id relation_to_head occupation].freeze

    # @param record [CensusRecord] The persisted row whose link is checked under lock.
    # @return [Symbol, GenerateFromCensusRecord::Result, nil] :linked for an existing
    #   match, :ambiguous for a tie, the generation result, or nil for an existing link.
    def self.call(record:)
      new(record:).call
    end

    def call
      record.with_lock do
        next if record.person_id

        match = probable_match
        case match
        when :ambiguous
          Rails.logger.warn("Ambiguous person match for census #{record.census_definition.id} row #{record.id}")
          :ambiguous
        when Person
          link_person!(match)
          :linked
        else
          GenerateFromCensusRecord.call(record:)
        end
      end
    end

    private

    attr_reader :record

    def initialize(record:)
      @record = record
    end

    def possible_matches
      Person.with_census_records
            .where(sex: record.sex, last_name: record.last_name, first_name: record.first_name)
            .order(:first_name, :middle_name)
    end

    # @return [Person, Symbol, nil] The best candidate, :ambiguous for equal
    #   best scores, or nil when no candidate passes the age check.
    def probable_match
      birth_year = record.implied_birth_year
      age = record.year - birth_year if birth_year
      probables = possible_matches.select { |match| match.similar_in_age?(record.year, age) }
      return probables.first if probables.size <= 1

      scores = probables.group_by { |match| match_score(match) }
      best_matches = scores.fetch(scores.keys.max)
      best_matches.one? ? best_matches.first : :ambiguous
    end

    # Only shared recorded values contribute evidence, including the paired
    # name and relationship of a household peer.
    def match_score(match)
      match.census_records.sum do |appearance|
        MATCH_FIELDS.count { |field| recorded_match?(record, appearance, field) } + household_match_score(appearance)
      end
    end

    def household_match_score(appearance)
      return 0 unless record.has_attribute?(:relation_to_head) && appearance.has_attribute?(:relation_to_head)

      appearance.fellows.sum do |match_fellow|
        record.fellows.count do |fellow|
          recorded_match?(fellow, match_fellow, :first_name) && recorded_match?(fellow, match_fellow, :relation_to_head)
        end
      end
    end

    # Earlier schedules never recorded relation_to_head. A column missing from
    # either schedule and an empty value in an existing column both lack evidence.
    def recorded_match?(left, right, field)
      return false unless left.has_attribute?(field) && right.has_attribute?(field)

      value = left[field]
      value.present? && value == right[field]
    end

    # Preserves the callback-free link write for existing matches and schedules
    # invalidation of the affected Census, Person, and Building pages after commit.
    # @raise [ActiveRecord::RecordNotSaved] The row could not be linked.
    def link_person!(person)
      unless record.update_column(:person_id, person.id)
        message = "Could not link census row #{record.id} to a person"
        raise ActiveRecord::RecordNotSaved.new(message, record)
      end

      ActiveRecord.after_all_transactions_commit { record.expire_public_detail_page }
      DetailPageDependencies.census_linked(record)
      Buildings::DetailPageDependencies.expire_resident_buildings(record.building_id)
      person.reload.save!
    end
  end
end
