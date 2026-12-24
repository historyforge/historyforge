# frozen_string_literal: true

module Buildings
  # Delivers bounded rows and grid preferences for the Buildings list.
  class GridController < ApplicationController
    include GridSearchParameters
    include SqlInjectionProtection

    wrap_parameters format: []

    # Returns one block of the filtered grid with links that retain the search criteria.
    def index
      authorize! :read, Building
      filters = grid_search_params(*SearchCriteria::GRID_PARAMETERS)
      navigation = filters.slice(:s, :scope, :sort, *SearchCriteria::NAVIGATION_FILTERS).merge(results: '1')
      search = SearchCriteria.new(
        row_parameters(filters),
        user: current_user,
        readable: method(:can_census?),
        creator_scope: method(:creator_search_scope)
      ).buildings(list_ability: current_ability)
      search.expanded = true
      render json: BuildingGridTranslator.new(search).row_data { |id| building_path(id, navigation:) }
    end

    # Uses the Buildings list's historical preference key for column updates.
    def columns
      authorize! :read, Building
      save_grid_columns(
        allowed_fields: BuildingSearch.new.all_fields,
        search_key: MainController.name,
        html_path: buildings_path,
        query: grid_results_query.except('format')
      )
    end

    def advanced_search_filters
      authorize! :read, Building
    end
  end
end
