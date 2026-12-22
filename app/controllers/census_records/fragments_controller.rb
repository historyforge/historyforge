# frozen_string_literal: true

module CensusRecords
  # Answers the cached record's Turbo Frame requests for Previous/Next links
  # and the locality menu using the current visitor's search and selection.
  class FragmentsController < RecordFragmentsController
    include CensusRoute

    CACHE_HEADER = 'X-HistoryForge-Census-Cache'
    CACHE_LOG_LABEL = DetailPageCache::LOG_LABEL
    NAVIGATION_FILTERS = CensusRoute::NAVIGATION_FILTERS

    before_action :check_access
    prepend_around_action :load_settings

    private

    # The census schedule must be visible before checking access to individual records.
    def check_access
      return permission_denied unless can_census?(year)

      response.set_header('X-Robots-Tag', 'noindex, nofollow') if ENV['DISALLOW_INDEXING'] == 'true'
    end

    def fragment_log_context
      "year=#{year}"
    end

    def render_locality_fragment
      @record_return_path = census_record_path(**census_route_options, id: @record.id, navigation: explicit_grid_navigation(*NAVIGATION_FILTERS))
      render partial: 'layouts/detail_localities_frame'
    end

    def render_navigation_fragment
      render partial: 'census_records/main/navigation_frame', locals: { record_id: @record.id, search: search_navigation_context }
    end
  end
end
