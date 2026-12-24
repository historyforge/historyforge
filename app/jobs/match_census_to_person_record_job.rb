# frozen_string_literal: true

class MatchCensusToPersonRecordJob < ApplicationJob
  # @param year [Integer] Federal census year in the queued job payload.
  # @param id [Integer] ID of the census row to match or generate a person from.
  # @return [Symbol, People::GenerateFromCensusRecord::Result, nil] The matching
  #   or generation outcome, or nil if the row already had a link.
  def perform(year, id)
    record = CensusRecord.for_year(year).find(id)
    People::MatchCensusToPersonRecord.call(record:)
  end
end
