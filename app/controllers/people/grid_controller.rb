# frozen_string_literal: true

module People
  # Delivers bounded rows to the People grid and saves its column preferences.
  class GridController < ApplicationController
    include GridSearchParameters
    include SqlInjectionProtection

    MAX_ROWS = 100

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

    # Updates the historical People column preference and returns to the HTML list.
    def columns
      authorize! :read, Person
      fields = Array(params.permit(f: [])[:f]).intersection(PersonSearch.new.all_fields)
      fields = nil if params[:columns_action] == 'defaults'
      RestoreAdvancedSearch.update_columns(fields:, user: current_user, session:, search_key: MainController.name)

      query = grid_results_query.except('format').merge('results' => '1')
      redirect_to "#{people_path}?#{query.to_query}", status: :see_other
    end

    private

    # @return [Hash] Search criteria with a nonnegative offset and an exclusive upper bound.
    def row_parameters(criteria)
      from = [criteria[:from].to_i, 0].max
      block_end = from + MAX_ROWS
      to = criteria[:to].presence&.to_i || block_end
      criteria.merge(from:, to: to.clamp(from, block_end))
    end
  end
end
