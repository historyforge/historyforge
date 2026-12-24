# frozen_string_literal: true

module Buildings
  # Prepares the address history editor from persisted relationships or a failed submission.
  class HistoryForm
    EarlierBuildings = Data.define(:ids, :year, :selected)
    Destination = Data.define(:building_id, :year, :selected) do
      # Preserve a destination the editor cannot read by omitting its inputs from the submission.
      def disabled? = building_id.present? && selected.nil?
    end

    attr_reader :revision, :outgoing_splits, :suggestions, :split, :combinations, :destination

    # Submitted fields take precedence over persisted values, including an explicitly blank selection.
    # @param building [Building] The building being edited.
    # @param ability [Ability] Determines which linked buildings may appear in the form.
    # @param submission [HistorySubmission, nil] The values to redisplay after a failed save.
    def initialize(building:, ability:, submission: nil)
      split_origin = submission&.split_origin
      combination_groups = submission&.combinations
      destination = submission&.destination
      picker = PredecessorOptions.new(building, ability)
      history = LoadHistory.new(building:, ability:)
      @outgoing_splits = history.outgoing.reject { |link| link.transition_type == 'combination' }
      @suggestions = picker.suggestions.first(5)

      parent_id, split_year = split_origin ? split_origin.values_at(:parent_id, :year) : [building.parent_id, building.hive_year]
      @split = earlier_buildings(picker, parent_id, split_year)
      @combinations = if combination_groups
                        combination_groups.map { |group| earlier_buildings(picker, group[:building_ids], group[:year]) }
                      else
                        saved_combinations(building).map do |year, units|
                          earlier_buildings(picker, units.map(&:id), year)
                        end
                      end

      return unless building.persisted?

      @revision = submission&.revision || building.history_revision
      destination_id, combination_year = if destination
                                           destination.values_at(:building_id, :year)
                                         else
                                           [building.combined_into_id, building.combined_year]
                                         end
      selected = picker.selected([destination_id].compact_blank).first
      @destination = Destination.new(building_id: destination_id, year: combination_year, selected:)
    end

    private

    # Match the history display without reordering an editor’s failed submission.
    def saved_combinations(building)
      building.combined_from.sort_by { |unit| [unit.combined_year || Float::INFINITY, unit.id] }
              .group_by(&:combined_year)
    end

    def earlier_buildings(picker, building_ids, year)
      ids = Array(building_ids)
      EarlierBuildings.new(ids:, year:, selected: picker.selected(ids.compact_blank))
    end
  end
end
