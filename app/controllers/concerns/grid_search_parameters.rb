# frozen_string_literal: true

module GridSearchParameters
  private

  # @return [Hash] URL criteria without display columns, reset, or row ranges.
  def grid_results_query
    request.query_parameters.except('f', 'reset', 'from', 'to')
  end

  # Extracts permitted grid criteria, leaving routing and saved-search controls to the controller.
  # @param extra_filters [Array] Additional strong-parameters filters accepted by this grid.
  # @return [ActiveSupport::HashWithIndifferentAccess] Sanitized search criteria.
  # @raise [SearchQueryBuilder::InvalidFilters] If the search filters are neither an object nor a string.
  def grid_search_params(*extra_filters)
    if params[:s].present? && !params[:s].is_a?(ActionController::Parameters) && !params[:s].is_a?(String)
      raise SearchQueryBuilder::InvalidFilters
    end

    params.except(*request.path_parameters.keys, :results).permit(
      :scope, :from, :to, :s, :f,
      { s: {}, g: {}, sort: {}, f: [] }, { f: {} },
      *extra_filters
    ).to_h
  end
end
