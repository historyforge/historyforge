# frozen_string_literal: true

module CensusRecords
  # Challenges and streams list CSV for the schedule selected by the URL.
  class ExportsController < ApplicationController
    include HasCensusDefinition
    include GridSearchParameters
    include RenderCsv
    include SqlInjectionProtection

    prepend_before_action :authorize_export
    prepend_around_action :load_settings
    prepend_before_action :authenticate_user!

    # Handles the list challenge or verified download.
    def index
      query = request.query_parameters
      filters = query['s']
      SearchQueryBuilder.parse_filters(filters) if query.key?('s') && !filters.is_a?(Hash)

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

    # Enforces the schedule's publication settings and record read policy for authenticated users.
    def authorize_export
      return permission_denied unless can_census?(year)

      authorize! :read, resource_class
    end
  end
end
