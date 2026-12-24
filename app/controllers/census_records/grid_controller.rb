# frozen_string_literal: true

module CensusRecords
  # Serves rows and search suggestions for a readable Census schedule.
  class GridController < ApplicationController
    include HasCensusDefinition
    include GridSearchParameters
    include SqlInjectionProtection

    prepend_before_action :authorize_grid
    prepend_around_action :load_settings

    # Rows are bounded; lookups and refinements use the full filtered scope.
    def index
      criteria = grid_search_params(*SearchCriteria::GRID_PARAMETERS)
      if params[:query_values].is_a?(String)
        search = build_search(criteria.except(:from, :to))
        render json: search.query_values(params[:query_values], params[:term].to_s.strip)
      elsif params[:refine] == '1'
        render json: build_search(criteria.except(:from, :to)).refinement_counts
      else
        search = build_search(row_parameters(criteria))
        navigation = criteria.slice(:s, :scope, :sort, *SearchCriteria::NAVIGATION_FILTERS).merge(results: '1')
        rows = CensusGridTranslator.new(search).row_data { |id| census_record_path(**census_route_options, id:, navigation:) }
        render json: rows
      end
    end

    # Keeps display preferences independent for each registered schedule.
    def columns
      save_grid_columns(
        allowed_fields: build_search({}).all_fields,
        search_key:,
        html_path: census_search_path(**census_route_options),
        query: grid_results_query.except('format')
      )
    end

    private

    delegate :search_key, to: :census_definition, private: true

    def authorize_grid
      return permission_denied unless can_census?(year)

      authorize! :read, resource_class
    end

    def build_search(criteria)
      CensusRecordSearch.generate(
        params: criteria,
        definition: census_definition,
        user: current_user,
        creator_scope: creator_search_scope(resource_class)
      )
    end
  end
end
