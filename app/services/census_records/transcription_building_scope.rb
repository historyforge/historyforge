# frozen_string_literal: true

module CensusRecords
  # Building choices used by Census autocomplete after the schedule access check.
  class TranscriptionBuildingScope
    # @param ability [Ability] The viewer's current permissions.
    # @param resource_class [Class<CensusRecord>] The selected schedule's model.
    # @return [ActiveRecord::Relation<Building>] Buildings available as autocomplete suggestions.
    def self.call(ability:, resource_class:)
      # Transcribers can reuse draft buildings created while entering earlier residents.
      return Building.all if ability.can?(:create, resource_class)

      Building.accessible_by(ability, :read)
    end
  end
end
