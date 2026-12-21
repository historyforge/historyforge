# frozen_string_literal: true

# Minimal discovery data. Index callers preload locality; linked people and
# buildings are only consulted for the detail representation.
class CensusRecordIndexSerializer < ApplicationSerializer
  # @param record [CensusRecord] A public census row.
  # @param url_options [Hash] Request URL options.
  def initialize(record, url_options:)
    super(CensusRecords::PublicRecord.new(record, url_options:))
  end

  def serializable_attributes
    %i[id name census canonical_url detail_url locality]
  end
end
