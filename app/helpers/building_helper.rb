# frozen_string_literal: true

module BuildingHelper
  def readable_nearby_buildings
    @building.neighbors.merge(Building.accessible_by(current_ability)).includes(:addresses).limit(5)
  end

  def mini_forge_buildings
    readable_nearby_buildings.map { |building| BuildingListingSerializer.new(building) }
  end

  def readable_building_transitions(transitions, endpoint)
    Buildings::HistoryLink.readable(transitions, endpoint, current_ability)
  end

  def mini_forge_layers
    MapOverlay.order(:position).where(active: true)
  end
end
