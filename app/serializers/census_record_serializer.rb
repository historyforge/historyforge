# frozen_string_literal: true

class CensusRecordSerializer < ApplicationSerializer
  # @param record [CensusRecord] A row authorized by the caller.
  # @param formatted [Boolean] Use legacy grid display values. Public Person observations use the recorded values.
  def initialize(record, formatted: true)
    super(record)
    @fields = CensusRecords::DisplayFields.new(record) if formatted
  end

  def serializable_hash
    return super unless @fields

    serializable_attributes.index_with { |attribute| @fields.value(attribute) }
  end

  def serializable_attributes
    attributes = %i[id name year occupation race sex age]
    attributes << :relation_to_head if object.respond_to?(:relation_to_head)
    attributes
  end
end
