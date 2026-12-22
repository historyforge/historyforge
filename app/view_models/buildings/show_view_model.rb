# frozen_string_literal: true

module Buildings
  # Presents an authorized building's HTML detail using the filtered evidence
  # for the visible page and unfiltered public evidence for discovery metadata.
  class ShowViewModel
    attr_reader :building, :navigation, :fields, :title, :canonical_url, :summary, :summary_source_links, :description,
                :incoming_history, :outgoing_history, :census_households, :photos, :audios, :videos, :narratives

    # @param building [Building] The record already authorized by the controller.
    # @param evidence [LoadEvidence] The visitor's readable evidence with their census filters applied.
    # @param public_evidence [LoadEvidence, nil] Unfiltered guest evidence, or nil for signed-in visitors.
    # @param people_visible [Boolean] Whether the visitor can see links to people.
    # @param ability [Ability] The visitor's permissions for the map and its nearby buildings.
    # @param map_locality_id [Integer, nil] The visitor's selected locality for map overlays.
    # @param url_options [Hash] Request URL options for canonical and source links.
    # @param navigation [Hash, nil] Criteria for previous and next links.
    def initialize(building:, evidence:, public_evidence:, people_visible:, ability:, map_locality_id:, url_options:, navigation:)
      @building = building
      @evidence = evidence
      @navigation = navigation
      @people_visible = people_visible
      @ability = ability
      @map_locality_id = map_locality_id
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

      representation = PublicBuildingSerializer.new(building, evidence:, url_options:, people_visible:)
      @canonical_url = representation.canonical_url
      @summary = representation.summary
      @summary_source_links = representation.summary_source_links(local: true) if @summary
      @public_representation = if public_evidence.equal?(evidence)
                                 representation
                               elsif public_evidence
                                 PublicBuildingSerializer.new(building, evidence: public_evidence, url_options:, people_visible:)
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

    # @return [Person, nil] The resident's linked person if visible to the current visitor.
    def person_for(resident)
      evidence.people_by_id[resident.person_id] if @people_visible
    end

    # @return [Enumerable<Building>] Up to five readable records near the mapped building.
    def nearby_buildings
      return [] unless building.lat?

      @nearby_buildings ||= building.neighbors.merge(Building.accessible_by(@ability)).includes(:addresses).limit(5)
    end

    # @return [Hash] Center, locality overlays, and readable markers for the browser map.
    def map_state
      {
        layers: {
          center: { lat: building.lat&.to_f, lng: building.lon&.to_f },
          layers: MapOverlay.visible_on_map(@map_locality_id).as_json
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
