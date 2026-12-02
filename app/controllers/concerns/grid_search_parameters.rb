# frozen_string_literal: true

module GridSearchParameters
  private

  def grid_search_params(*extra_filters)
    if params[:s].present? && !params[:s].is_a?(ActionController::Parameters) && !params[:s].is_a?(String)
      raise SearchQueryBuilder::InvalidFilters
    end

    params.permit(
      :scope, :from, :to, :s, :f,
      { s: {}, g: {}, sort: {}, f: [] }, { f: {} },
      *extra_filters
    ).to_h
  end
end
