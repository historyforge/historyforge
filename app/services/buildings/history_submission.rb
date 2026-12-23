# frozen_string_literal: true

module Buildings
  # Separates permitted building attributes from submitted history relationships.
  class HistorySubmission
    attr_reader :split_origin, :combinations, :destination, :revision

    # @param attributes [ActionController::Parameters] Permitted building form attributes.
    def initialize(attributes)
      @attributes = attributes.dup
      @split_origin = @attributes.delete(:split_origin)&.to_h&.symbolize_keys
      @combinations = @attributes.delete(:combinations)&.values&.map { |group| group.to_h.symbolize_keys }
      @destination = @attributes.delete(:combination_destination)&.to_h&.symbolize_keys
      @revision = @attributes.delete(:history_revision)
      # Current forms override legacy split fields when both are submitted.
      @attributes = @attributes.except(:parent_id, :hive_year) if split_origin
    end

    # @return [Boolean] Whether the edits, relationships, and optional review were saved.
    # @raise [CanCan::AccessDenied] A submitted relationship points to an unreadable building.
    def save(building, ability:, reviewer: nil)
      Building.where(id: related_ids).each { |record| ability.authorize!(:read, record) }
      Save.run(
        building, @attributes,
        split_origin:, combinations:, combination_destination: destination, history_revision: revision, reviewer:
      )
    end

    private

    def related_ids
      ids = Array(combinations).flat_map { |group| Array(group[:building_ids]) }
      ids << (split_origin ? split_origin[:parent_id] : @attributes[:parent_id])
      ids << destination[:building_id] if destination
      ids.compact_blank
    end
  end
end
