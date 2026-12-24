# frozen_string_literal: true

module GridSearchParameters
  MAX_ROWS = 100

  private

  # @return [Hash] URL criteria without display columns, reset, or row ranges.
  def grid_results_query
    request.query_parameters.except('f', 'reset', 'from', 'to')
  end

  # Saves allowed display fields (or resets to defaults) and keeps the current grid criteria.
  def save_grid_columns(allowed_fields:, search_key:, html_path:, query: grid_results_query)
    fields = Array(params.permit(f: [])[:f]).intersection(allowed_fields)
    fields = nil if params[:columns_action] == 'defaults'
    RestoreAdvancedSearch.update_columns(fields:, user: current_user, session:, search_key:)
    redirect_to "#{html_path}?#{query.merge('results' => '1').to_query}", status: :see_other
  end

  # @return [Hash] Search criteria with a nonnegative offset and an exclusive upper bound.
  def row_parameters(criteria)
    from = [criteria[:from].to_i, 0].max
    block_end = from + MAX_ROWS
    to = criteria[:to].presence&.to_i || block_end
    criteria.merge(from:, to: to.clamp(from, block_end))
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
      :scope, :from, :to, :s, :f, :locality_slug,
      { s: {}, g: {}, sort: {}, f: [] }, { f: {} },
      *extra_filters
    ).to_h
  end

  # Grid links carry search criteria independently of row ranges and columns.
  def grid_navigation(criteria, *extra_filters)
    criteria.slice(:s, :scope, :sort, :locality_slug, *extra_filters).merge(results: '1')
  end
end
