# frozen_string_literal: true

module GlobalSearch
  # Keeps the projection in the transaction that owns the changed Census row.
  module CensusChange
    # Re-read publication from the database even if the in-memory record was
    # loaded before another editor reviewed it. No-op saves hold no row lock.
    # @param record [CensusRecord] Just saved, before commit.
    def self.saved(record)
      type = record.census_definition.id
      return unless DocumentRegistry.source_types.include?(type)
      return unless record.saved_changes.keys.intersect?(DocumentRegistry.fetch(type).dependencies)

      ids = record.saved_change_to_id? ? record.saved_change_to_id.compact : [record.id]
      DocumentWriter.refresh(type, ids:)
    end

    # @param record [CensusRecord] Destroyed row, whose ID may have unsaved edits.
    def self.destroyed(record)
      type = record.census_definition.id
      return unless DocumentRegistry.source_types.include?(type)

      DocumentWriter.refresh(type, ids: [record.id_in_database])
    end
  end
end
