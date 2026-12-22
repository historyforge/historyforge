# frozen_string_literal: true

module People
  # Serves the visitor's locality menu for a readable person.
  class FragmentsController < RecordFragmentsController
    CACHE_HEADER = 'X-HistoryForge-People-Cache'
    CACHE_LOG_LABEL = DetailPageCache::LOG_LABEL
    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    private

    def resource_class
      Person
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      render partial: 'layouts/person_locality_menu',
             locals: { localities: LocalityPicker.entries, active_locality: Current.locality_id,
                       return_path: person_path(@record, navigation:) }
    end
  end
end
