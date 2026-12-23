# frozen_string_literal: true

# Resolves the grid search when the visitor follows a record navigation link.
module SearchResultNavigation
  extend ActiveSupport::Concern

  include AdvancedRestoreSearch
  include BotDetection

  included do
    prepend_before_action :protect_navigation_response, only: %i[previous return_to_search next]
    helper_method :detail_navigation_params
  end

  # Follows the previous result, wrapping from the first result to the last.
  def previous
    follow_search_result(:previous_id)
  end

  # Returns with explicit criteria, or lets the grid restore its usual search.
  def return_to_search
    readable_navigation_record
    navigation = explicit_grid_navigation(*self.class::NAVIGATION_FILTERS)
    destination = navigation ? grid_results_path(**navigation) : restored_search_location(action: :index)
    redirect_to destination, status: :see_other
  end

  # Follows the next result, wrapping from the last result to the first.
  def next
    follow_search_result(:next_id)
  end

  private

  # @return [Hash, nil] Explicit criteria for personalized pages. Shared navigation uses bare links.
  def detail_navigation_params
    explicit_grid_navigation(*self.class::NAVIGATION_FILTERS) unless @shared_detail_navigation
  end

  # @return [Hash, nil] Explicit grid criteria or the visitor's remembered search.
  def search_navigation_context
    context = explicit_grid_navigation(*self.class::NAVIGATION_FILTERS) ||
              ExtractNavigationParams.call(user: current_user, session:, search_key:, filters: remembered_navigation_filters)
    return unless context && (context[:scope].nil? || context[:scope].is_a?(String))

    context.merge(results: '1')
  end

  def protect_navigation_response
    no_store
    response.headers['X-Robots-Tag'] = 'noindex, nofollow'
    head :not_found if bot?
  end

  def readable_navigation_record
    record = resource_class.find(params[:id])
    authorize! :read, record
    record
  end

  def follow_search_result(neighbor_key)
    record = readable_navigation_record
    navigation = search_navigation_context
    neighbors = navigation_search(navigation || {}).adjacent_record_ids(record.id)
    unless neighbors
      return redirect_to grid_results_path(**(navigation || {})), status: :see_other,
                         notice: 'This record is no longer in your search results.'
    end

    redirect_to navigation_detail_path(neighbors.fetch(neighbor_key), navigation:), status: :see_other
  end
end
