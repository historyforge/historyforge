# frozen_string_literal: true

module CensusRecords
  # Follows ordered records within the readable schedule selected by the URL.
  class NavigationController < ApplicationController
    include SearchResultNavigation
    include HasCensusDefinition

    NAVIGATION_FILTERS = SearchCriteria::NAVIGATION_FILTERS

    prepend_around_action :load_settings
    before_action :authorize_schedule

    private

    delegate :search_key, to: :census_definition, private: true

    def authorize_schedule
      permission_denied unless can_census?(year)
    end

    # A bare return lets the landing page restore the search for this schedule.
    def return_to_search_path(navigation)
      navigation ? super : census_records_path(**census_route_options)
    end

    def navigation_search(criteria)
      CensusRecordSearch.generate(
        params: criteria,
        definition: census_definition,
        user: current_user,
        creator_scope: creator_search_scope(resource_class)
      )
    end

    def navigation_detail_path(id, navigation: nil)
      census_record_path(**census_route_options, id:, navigation:)
    end

    def grid_results_path(**criteria)
      census_search_path(**criteria, **census_route_options)
    end
  end
end
