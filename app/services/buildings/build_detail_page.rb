# frozen_string_literal: true

module Buildings
  # Assembles the HTML presentation with filtered content and unfiltered guest metadata.
  module BuildDetailPage
    # Check for annotations in the detail lookup. Buildings with annotations
    # still load them through the association to preserve overlay ordering.
    # @param id [String, Integer] Building ID from the detail route.
    # @return [Building] Record with a linked_annotations flag. The caller must authorize it.
    # @raise [ActiveRecord::RecordNotFound] if the building does not exist.
    def self.find_building(id)
      Building.select(<<~SQL.squish).find(id)
        buildings.*,
        EXISTS (SELECT 1 FROM annotations WHERE building_id = buildings.id) AS linked_annotations
      SQL
    end

    # @param building [Building] The authorized record from {.find_building}.
    # @param user [User, nil] The current viewer, or nil for a guest.
    # @param overlay_generation [String, nil] Captured only for cacheable public documents.
    # @return [ShowViewModel] The building's detail page.
    def self.call(building:, user:, ability:, map_locality_id:, url_options:,
                  overlay_generation: nil, year: nil, census_definition: nil, census_search: nil)
      evidence = detail_evidence(building:, user:, ability:, year:, census_definition:, census_search:)
      unless user
        filtered = [year, census_definition, census_search].any?(&:present?)
        public_evidence = filtered ? detail_evidence(building:, user: nil) : evidence
      end

      ShowViewModel.new(building:, evidence:, public_evidence:, ability:, map_locality_id:,
                        url_options:, overlay_generation:)
    end

    # Both the visible households and the unfiltered public citations use the page projection.
    def self.detail_evidence(**options)
      LoadEvidence.new(**options, resident_loader: DetailPageResidents)
    end
    private_class_method :detail_evidence
  end
end
