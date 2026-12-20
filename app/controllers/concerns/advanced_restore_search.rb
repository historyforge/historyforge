# frozen_string_literal: true

module AdvancedRestoreSearch
  extend ActiveSupport::Concern
  include GridSearchParameters

  included do
    before_action :restore_search, only: :index, if: -> { request.format.html? }
    helper_method :grid_results_query
  end

  def columns
    fields = Array(params.permit(f: [])[:f]).intersection(@search.all_fields)
    fields = nil if params[:columns_action] == 'defaults'
    RestoreAdvancedSearch.update_columns(fields:, user: current_user, session:, search_key:)
    redirect_to "#{grid_results_path}?#{grid_results_query.merge('results' => '1').to_query}", status: :see_other
  end

  private

  # @return [String] The grid path to revisit after updating column preferences.
  def grid_results_path(**query)
    url_for(action: :index, only_path: true, **query)
  end

  def grid_results_query
    request.query_parameters.except('f', 'reset', 'from', 'to')
  end

  def grid_search_params(...)
    super.tap { |search| search[:f] = @preferred_grid_columns if @preferred_grid_columns && !search.key?(:f) }
  end

  def grid_navigation_context(*additional_keys)
    search_params.slice(:s, :scope, :sort, *additional_keys).merge(results: '1')
  end

  # @return [Hash, nil] Explicit grid criteria carried by a result link.
  def explicit_grid_navigation(*additional_keys)
    context = params[:navigation]
    if context.is_a?(ActionController::Parameters) && context[:results] == '1'
      context.slice(:results, :s, :scope, :sort, *additional_keys).to_unsafe_h
    end
  end

  def grid_navigation_params(*additional_keys)
    explicit_grid_navigation(*additional_keys) || saved_grid_navigation
  end

  # @return [Hash, nil] Saved criteria usable for grid navigation for this visitor and grid.
  def saved_grid_navigation
    ExtractNavigationParams.call(user: current_user, session:, search_key:)
  end

  def restore_search
    query = request.query_parameters.with_indifferent_access
    query[:s] = SearchQueryBuilder.parse_filters(query[:s]) if query.key?(:s) && !query[:reset]
    redirect_url = RestoreAdvancedSearch.call(
      params: query,
      user: current_user,
      session:,
      search_key:,
      action: params[:action]
    )

    if redirect_url
      redirect_url = redirect_url.merge(forge_view: '1') if params[:forge_view] == '1'
      redirect_to restored_search_location(redirect_url)
    elsif !query.key?(:f)
      @preferred_grid_columns = RestoreAdvancedSearch.columns(user: current_user, session:, search_key:)
    end
  end

  # @param options [Hash] Restored criteria and the current controller action.
  # @return [Hash, String] The destination after restoring or clearing a search.
  def restored_search_location(options)
    options
  end

  def search_key
    self.class.name
  end
end
