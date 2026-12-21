# frozen_string_literal: true

module BuildingHelper
  # @return [Array<Buildings::HistoryLink>] Transitions the editor can read at the given endpoint.
  def readable_building_transitions(transitions, endpoint)
    Buildings::HistoryLink.readable(transitions, endpoint, current_ability)
  end
end
