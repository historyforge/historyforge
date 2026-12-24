# frozen_string_literal: true

module CensusRecords
  # Challenges and streams list CSV for the schedule selected by the URL.
  class ExportsController < ApplicationController
    include HasCensusDefinition
    include GridSearchParameters
    include RenderCsv
    include SqlInjectionProtection

    prepend_before_action :redirect_filtered_landing, only: :index
    prepend_before_action :authorize_export
    prepend_around_action :load_settings

    # Keeps the existing unfiltered landing download URL.
    def index
      search
    end

    # Handles the search challenge or a verified download.
    def search
      path = census_search_path(**census_route_options, format: :csv)
      render_csv("census-records-#{year}", resource_class, path:, values_for: DisplayFields.method(:values)) do
        @search = CensusRecordSearch.generate(
          params: grid_search_params(*SearchCriteria::GRID_PARAMETERS).except(:from, :to),
          definition: census_definition,
          user: current_user,
          creator_scope: creator_search_scope(resource_class)
        )
      end
    end

    private

    def authorize_export
      return permission_denied unless can_census?(year)

      authorize! :read, resource_class
    end

    # A filtered landing download redirects to the canonical search URL with its original query.
    def redirect_filtered_landing
      query = request.query_parameters
      return unless SearchCriteria.filtered_landing?(query)

      filters = query['s']
      SearchQueryBuilder.parse_filters(filters) if query.key?('s') && !filters.is_a?(Hash)
      response.headers['X-Robots-Tag'] = VerifyCsvDownload::ROBOTS_TAG
      path = census_search_path(**census_route_options, format: request.path_parameters[:format])
      redirect_to "#{path}?#{request.query_string}", allow_other_host: false, status: :moved_permanently
    end
  end
end
