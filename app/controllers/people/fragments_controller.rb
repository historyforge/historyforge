# frozen_string_literal: true

module People
  # Serves live frame responses for an authorized person detail page.
  class FragmentsController < RecordFragmentsController
    CACHE_HEADER = 'X-HistoryForge-People-Cache'
    CACHE_LOG_LABEL = DetailPageCache::LOG_LABEL
    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    private

    def resource_class
      Person
    end

    # @return [String] The grid's persisted search key for navigation on detail pages.
    def search_key
      MainController.name
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      render partial: 'layouts/person_locality_menu',
             locals: { localities: LocalityPicker.entries, active_locality: Current.locality_id,
                       return_path: person_path(@record, navigation:) }
    end

    def render_navigation_fragment
      navigation = search_navigation_context
      render partial: 'layouts/detail_navigation_frame',
             locals: { frame_id: 'person-record-navigation',
                       previous_path: previous_person_path(@record, navigation:),
                       next_path: next_person_path(@record, navigation:) }
    end
  end
end
