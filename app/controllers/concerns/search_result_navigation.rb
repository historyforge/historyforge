# frozen_string_literal: true

# Redirects from a readable record to its neighbor in the current grid search.
module SearchResultNavigation
  extend ActiveSupport::Concern

  include AdvancedRestoreSearch
  include BotDetection

  included do
    prepend_before_action :protect_navigation_response, only: %i[previous next]
  end

  # Follows the previous result, or returns to the current record at the beginning.
  def previous
    follow_search_result(:previous_id, 'beginning')
  end

  # Follows the next result, or returns to the current record at the end.
  def next
    follow_search_result(:next_id, 'end')
  end

  private

  def protect_navigation_response
    no_store
    response.headers['X-Robots-Tag'] = 'noindex, nofollow'
    head :not_found if bot?
  end

  # @return [Hash, nil] Link criteria, with saved criteria promoted to explicit
  #   navigation so subsequent clicks are independent of changes in other tabs.
  def search_navigation_context
    return if bot?

    context = grid_navigation_params(*self.class::NAVIGATION_FILTERS)
    return unless context && (context[:scope].nil? || context[:scope].is_a?(String))

    context.merge(results: '1')
  end

  def follow_search_result(neighbor_key, edge)
    record = resource_class.find(params[:id])
    authorize! :read, record
    navigation = search_navigation_context
    unless navigation
      set_navigation_notice('Start a search to navigate between results.')
      return redirect_to navigation_detail_path(record.id), status: :see_other
    end

    neighbors = navigation_search(navigation).adjacent_record_ids(record.id)
    unless neighbors
      return redirect_to grid_results_path(**navigation), status: :see_other,
                         notice: 'This record is no longer in your search results.'
    end

    destination = neighbors[neighbor_key]
    set_navigation_notice("You've reached the #{edge} of your search results.") unless destination
    redirect_to navigation_detail_path(destination || record.id, navigation:), status: :see_other
  end

  def set_navigation_notice(message)
    flash[:notice] = message
  end
end
