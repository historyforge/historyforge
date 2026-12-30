# frozen_string_literal: true

module GlobalSearch
  # Keeps the projection in the transaction that owns the changed source row.
  module DocumentChange
    # Re-read publication from the database even if the in-memory record was
    # loaded before another editor reviewed it. No-op saves hold no row lock.
    # @param record [CensusRecord, Person, PersonName, Building, Address, Photograph] Just saved, before commit.
    def self.saved(record)
      type = DocumentRegistry.source_for(record)
      return unless type
      return unless record.saved_changes.keys.intersect?(DocumentRegistry.fetch(type).dependencies)

      ids = record.saved_change_to_id? ? record.saved_change_to_id.compact : [record.id]
      DocumentWriter.refresh(type, ids:)
    end

    # @param record [CensusRecord, Person, PersonName, Building, Address, Photograph] Destroyed row with persisted ID.
    def self.destroyed(record)
      type = DocumentRegistry.source_for(record)
      return unless type

      DocumentWriter.refresh(type, ids: [record.id_in_database])
    end
  end
end
