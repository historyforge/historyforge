# frozen_string_literal: true

module Buildings
  # Presents an authorized building's HTML detail using the filtered evidence
  # for the visible page and unfiltered public evidence for discovery metadata.
  class ShowViewModel
    attr_reader :building, :fields, :title, :canonical_url, :summary, :summary_source_links, :description,
                :incoming_history, :outgoing_history, :census_households, :photos, :audios, :videos, :narratives

    # @param building [Building] The record already authorized by the controller.
    # @param evidence [LoadEvidence] The visitor's readable evidence with their census filters applied.
    # @param public_evidence [LoadEvidence, nil] Unfiltered guest evidence, or nil for signed-in visitors.
    # @param ability [Ability] The visitor's permissions for the map and its nearby buildings.
    # @param map_locality_id [Integer, nil] The visitor's selected locality for map overlays.
    # @param overlay_generation [String, nil] Public Building cache generation, absent for live maps.
    # @param url_options [Hash] Request URL options for canonical and source links.
    def initialize(building:, evidence:, public_evidence:, ability:, map_locality_id:, url_options:, overlay_generation:)
      @building = building
      @evidence = evidence
      @ability = ability
      @map_locality_id = map_locality_id
      @overlay_generation = overlay_generation
      @fields = DetailFields.new(building)
      @title = fields.name || fields.street_address
      @description = building.description&.body
      @incoming_history = evidence.incoming_history
      @outgoing_history = evidence.outgoing_history
      @census_households = evidence.census_households
      @photos = evidence.photos
      @audios = evidence.audios
      @videos = evidence.videos
      @narratives = evidence.narratives

      representation = PublicBuildingSerializer.new(building, evidence:, url_options:)
      @canonical_url = representation.canonical_url
      @summary = representation.summary
      @summary_source_links = representation.summary_source_links(local: true) if @summary
      @public_representation = if public_evidence.equal?(evidence)
                                 representation
                               elsif public_evidence
                                 PublicBuildingSerializer.new(building, evidence: public_evidence, url_options:)
                               end
    end

    def meta_description = @public_representation&.description

    # @return [Hash, nil] Structured metadata for guests.
    def json_ld
      BuildingJsonLdSerializer.new(@public_representation).serializable_hash if @public_representation
    end

    # @return [Building, nil] The readable predecessor whose residents appear on this page.
    def predecessor_for(building_id)
      @predecessor_links ||= incoming_history.index_by(&:predecessor_id)
      @predecessor_links[building_id]&.predecessor
    end

    # @return [Integer, nil] ID for the resident's Person link, if readable.
    def person_id_for(resident)
      id = resident.person_id
      id if id && evidence.readable_person_ids.include?(id)
    end

    # Geocoder still selects distance for ordering. The map and its fallback
    # links need only marker fields and addresses, unlike the merge dialog.
    # @return [Enumerable<Building>] Up to five authorized, read-only neighbors.
    def nearby_buildings
      return [] unless building.lat?

      @nearby_buildings ||= building.nearbys(
        Building::NEARBY_DISTANCE,
        select: 'buildings.id, buildings.name, buildings.lat, buildings.lon, buildings.year_earliest, ' \
                'buildings.year_latest, buildings.building_types_mask',
        select_bearing: false
      ).merge(Building.accessible_by(@ability)).includes(:addresses).limit(5).readonly
    end

    # @return [Hash] Center, locality overlays, and readable markers for the browser map.
    def map_state
      {
        layers: {
          center: { lat: building.lat&.to_f, lng: building.lon&.to_f },
          layers: MapLayers.call(locality_id: @map_locality_id, generation: @overlay_generation)
        },
        buildings: {
          buildings: nearby_buildings.map { |nearby| BuildingListingSerializer.new(nearby) }.as_json,
          editable: @ability.can?(:update, building)
        }
      }
    end

    private

    attr_reader :evidence
  end
end
