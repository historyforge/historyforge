# frozen_string_literal: true

module Buildings
  # Delivers the Buildings CSV challenge and streams the full search after verification.
  class ExportsController < ApplicationController
    include GridSearchParameters
    include RenderCsv
    include SqlInjectionProtection

    prepend_before_action :authenticate_user!

    wrap_parameters format: []

    # Authorizes both requests and builds the expanded list only for a verified download.
    def index
      authorize! :read, Building
      render_csv(
        'buildings', Building,
        path: download_buildings_csv_path,
        retry_path: buildings_path(format: :csv),
        values_for: SearchFields.method(:values)
      ) do
        filters = grid_search_params(*SearchCriteria::GRID_PARAMETERS).except(:from, :to)
        @search = SearchCriteria.new(
          filters,
          user: current_user,
          readable: method(:can_census?),
          creator_scope: method(:creator_search_scope)
        ).buildings(list_ability: current_ability)
        @search.expanded = true
      end
    end
  end
end
