# frozen_string_literal: true

module Buildings
  # Assembles the HTML presentation with filtered content and unfiltered guest metadata.
  module BuildDetailPage
    # @param building [Building] The record authorized by the caller.
    # @param user [User, nil] The current viewer, or nil for a guest.
    # @return [ShowViewModel] The building's detail page.
    def self.call(building:, user:, ability:, people_visible:, map_locality_id:, url_options:, navigation:,
                  year: nil, census_definition: nil, census_search: nil)
      evidence = LoadEvidence.new(building:, user:, ability:, year:, census_definition:, census_search:)
      unless user
        filtered = [year, census_definition, census_search].any?(&:present?)
        public_evidence = filtered ? LoadEvidence.new(building:, user: nil) : evidence
      end

      ShowViewModel.new(building:, evidence:, public_evidence:, people_visible:, ability:, map_locality_id:,
                        url_options:, navigation:)
    end
  end
end
