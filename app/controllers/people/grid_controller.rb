# frozen_string_literal: true

module People
  # Delivers bounded rows to the People grid and saves its column preferences.
  class GridController < ApplicationController
    include GridSearchParameters
    include SqlInjectionProtection

    before_action :require_people_visibility

    # @return [void] One block of rows in search order, without changing the saved search.
    def index
      authorize! :read, Person
      criteria = grid_search_params
      navigation = criteria.slice(:s, :scope, :sort).merge(results: '1')
      search = PersonSearch.generate(
        params: row_parameters(criteria),
        user: current_user,
        creator_scope: creator_search_scope(Person)
      )
      render json: PersonGridTranslator.new(search).row_data { |id| person_path(id, navigation:) }
    end

    # Renders the filter metadata used by the People grid without restoring a search.
    def advanced_search_filters
      authorize! :read, Person
    end

    # Updates the historical People column preference and returns to the HTML list.
    def columns
      authorize! :read, Person
      save_grid_columns(
        allowed_fields: PersonSearch.new.all_fields,
        search_key: MainController.name,
        html_path: people_path,
        query: grid_results_query.except('format')
      )
    end
  end
end
