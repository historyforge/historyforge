# frozen_string_literal: true

class MatchCensusToPersonRecordJob < ApplicationJob
  include FastMemoize

  # @param year [Integer] Federal census year in the queued job payload.
  # @param id [Integer] ID of the census row to match or generate a person from.
  # @return [Symbol, People::GenerateFromCensusRecord::Result, nil] The matching
  #   or generation outcome, or nil if the row already had a link.
  def perform(year, id)
    @census_record = CensusRecord.for_year(year).find(id)

    @census_record.with_lock do
      next if @census_record.person_id

      match = probable_match
      case match
      when :ambiguous
        Rails.logger.warn("Ambiguous person match for census #{@census_record.census_definition.id} row #{id}")
        :ambiguous
      when Person
        link_person!(match)
        :linked
      else
        People::GenerateFromCensusRecord.call(record: @census_record)
      end
    end
  end

  private

  def possible_matches
    Person.with_census_records
          .where(sex: @census_record.sex, last_name: @census_record.last_name, first_name: @census_record.first_name)
          .order(:first_name, :middle_name)
  end
  memoize :possible_matches

  # @return [Person, Symbol, nil] The best candidate, :ambiguous for equal
  #   best scores, or nil when no candidate passes the age check.
  def probable_match
    record = @census_record
    probables = possible_matches.select { |match| match.similar_in_age?(record.year, record.age) }
    return probables.first if probables.size <= 1

    scores = probables.group_by { |match| match_score(match) }
    best_matches = scores.fetch(scores.keys.max)
    best_matches.one? ? best_matches.first : :ambiguous
  end

  # A person with no linked Census rows contributes no scoring evidence.
  def match_score(match)
    record = @census_record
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

  # Preserves the legacy link write for existing matches and expires pages
  # explicitly because the write bypasses Census callbacks.
  def link_person!(person)
    unless @census_record.update_column(:person_id, person.id)
      message = "Could not link census row #{@census_record.id} to a person"
      raise ActiveRecord::RecordNotSaved.new(message, @census_record)
    end

    ActiveRecord.after_all_transactions_commit { @census_record.expire_public_detail_page }
    People::DetailPageDependencies.expire_all
    Buildings::DetailPageDependencies.expire_resident_buildings(@census_record.building_id)
    person.reload.save!
  end
end
