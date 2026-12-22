# frozen_string_literal: true

module Buildings
  # Serves the visitor's locality menu for a readable building.
  class FragmentsController < RecordFragmentsController
    CACHE_HEADER = 'X-HistoryForge-Buildings-Cache'
    CACHE_LOG_LABEL = DetailPageCache::LOG_LABEL
    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    private

    def resource_class
      Building
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record_return_path = building_path(@record, navigation:)
      render partial: 'layouts/detail_localities_frame'
    end
  end
end
