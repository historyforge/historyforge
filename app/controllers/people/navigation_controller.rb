# frozen_string_literal: true

module People
  # Follows the People grid order using explicit link criteria or the remembered search.
  class NavigationController < ApplicationController
    include SearchResultNavigation

    before_action :require_people_visibility

    NAVIGATION_FILTERS = [].freeze

    private

    # Keep reading searches saved by the People index.
    def search_key
      MainController.name
    end

    def resource_class
      Person
    end

    def navigation_search(criteria)
      PersonSearch.generate(
        params: criteria,
        user: current_user,
        creator_scope: creator_search_scope(Person)
      )
    end

    def navigation_detail_path(id, navigation: nil)
      person_path(id, navigation:)
    end

    def grid_results_path(**criteria)
      people_path(**criteria)
    end
  end
end
