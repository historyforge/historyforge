# frozen_string_literal: true

module BuildingHelper
  # @param building [Building] The mapped building whose nearby records are displayed.
  # @return [ActiveRecord::Relation] Up to five nearby buildings the visitor can read.
  def readable_nearby_buildings(building)
    building.neighbors.merge(Building.accessible_by(current_ability)).includes(:addresses).limit(5)
  end

  # @return [Array<BuildingListingSerializer>] Readable marker data for the detail map.
  def mini_forge_buildings(building)
    readable_nearby_buildings(building).map { |nearby| BuildingListingSerializer.new(nearby) }
  end

  def readable_building_transitions(transitions, endpoint)
    Buildings::HistoryLink.readable(transitions, endpoint, current_ability)
  end

  def mini_forge_layers
    MapOverlay.visible_on_map(Current.locality_id)
  end
end
