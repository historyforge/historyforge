# frozen_string_literal: true

module People
  # Links an unlinked Census row to the strongest existing match or generates a Person.
  class MatchCensusToPersonRecord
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
      probables = possible_matches.select { |match| match.similar_in_age?(record.year, record.age) }
      return probables.first if probables.size <= 1

      scores = probables.group_by { |match| match_score(match) }
      best_matches = scores.fetch(scores.keys.max)
      best_matches.one? ? best_matches.first : :ambiguous
    end

    # A person with no linked Census rows contributes no scoring evidence.
    def match_score(match)
      match.census_records.sum do |match_record|
        score = 0
        score += 1 if match_record.race == record.race
        score += 1 if match_record.building_id == record.building_id
        score += 1 if match_record.relation_to_head == record.relation_to_head
        score += 1 if match_record.occupation == record.occupation
        match_record.fellows.each do |match_fellow|
          score += record.fellows.count do |fellow|
            fellow.first_name == match_fellow.first_name && fellow.relation_to_head == match_fellow.relation_to_head
          end
        end
        score
      end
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
