# frozen_string_literal: true

module CensusRecords
  # Serves the visitor's locality menu for a readable Census record.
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
  end
end
