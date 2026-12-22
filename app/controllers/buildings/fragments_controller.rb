# frozen_string_literal: true

module Buildings
  # Serves live frame responses for an authorized building detail page.
  class FragmentsController < RecordFragmentsController
    CACHE_HEADER = 'X-HistoryForge-Buildings-Cache'
    CACHE_LOG_LABEL = DetailPageCache::LOG_LABEL
    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    private

    def resource_class
      Building
    end

    # @return [String] The grid's persisted search key for detail navigation.
    def search_key
      MainController.name
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record_return_path = building_path(@record, navigation:)
      render partial: 'layouts/detail_localities_frame'
    end

    def render_navigation_fragment
      navigation = search_navigation_context
      render partial: 'layouts/detail_navigation_frame',
             locals: { frame_id: 'building-record-navigation',
                       previous_path: previous_building_path(@record, navigation:),
                       next_path: next_building_path(@record, navigation:) }
    end
  end
end
