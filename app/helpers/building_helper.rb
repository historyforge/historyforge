# frozen_string_literal: true

module BuildingHelper
  def readable_nearby_buildings
    @building.neighbors.merge(Building.accessible_by(current_ability)).includes(:addresses).limit(5)
  end

  def mini_forge_buildings
    readable_nearby_buildings.map { |building| BuildingListingSerializer.new(building) }
  end

  def readable_building_transitions(transitions, endpoint)
    readable = Building.accessible_by(current_ability)
    transitions.where("#{endpoint}_id" => readable.select(:id))
               .includes(endpoint => :addresses).order(:effective_year, "#{endpoint}_id")
  end

  def mini_forge_layers
    MapOverlay.order(:position).where(active: true)
  end
end
