# frozen_string_literal: true

module Buildings
  # Follows the Buildings grid order using explicit link criteria or the remembered search.
  class NavigationController < ApplicationController
    include SearchResultNavigation

    NAVIGATION_FILTERS = SearchCriteria::NAVIGATION_FILTERS

    private

    # Keep reading the search saved by the Buildings index.
    def search_key
      MainController.name
    end

    def resource_class
      Building
    end

    def navigation_search(criteria)
      search = SearchCriteria.new(
        criteria,
        user: current_user,
        readable: method(:can_census?),
        creator_scope: method(:creator_search_scope)
      ).buildings(list_ability: current_ability)
      search.expanded = true
      search
    end

    def navigation_detail_path(id, navigation: nil)
      building_path(id, navigation:)
    end

    def grid_results_path(**criteria)
      buildings_path(**criteria)
    end
  end
end
