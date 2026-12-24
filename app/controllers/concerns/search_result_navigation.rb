# frozen_string_literal: true

# Resolves the grid search when the visitor follows a record navigation link.
module SearchResultNavigation
  extend ActiveSupport::Concern

  include RecordNavigationContext
  include BotDetection

  included do
    prepend_before_action :protect_navigation_response, only: %i[previous return_to_search next]
  end

  # Follows the previous result, wrapping from the first result to the last.
  def previous
    follow_search_result(:previous_id)
  end

  # Returns with explicit criteria, or lets the grid restore its usual search.
  def return_to_search
    readable_navigation_record
    navigation = explicit_grid_navigation(*self.class::NAVIGATION_FILTERS)
    redirect_to return_to_search_path(navigation), status: :see_other
  end

  # Follows the next result, wrapping from the last result to the first.
  def next
    follow_search_result(:next_id)
  end

  private

  # @return [String] The grid URL, with explicit criteria when supplied.
  def return_to_search_path(navigation)
    grid_results_path(**(navigation || {}))
  end

  # @return [Hash, nil] Explicit grid criteria or the visitor's remembered search.
  def search_navigation_context
    context = explicit_grid_navigation(*self.class::NAVIGATION_FILTERS) ||
              ExtractNavigationParams.call(
                user: current_user, session:, search_key:, filters: self.class::NAVIGATION_FILTERS
              )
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
    neighbors = with_search_locality(navigation) do
      navigation_search(navigation || {}).adjacent_record_ids(record.id)
    end
    unless neighbors
      notice = SearchResultNotice.call(record:, navigation:)
      return redirect_to grid_results_path(**(navigation || {})), status: :see_other, notice:
    end

    redirect_to navigation_detail_path(neighbors.fetch(neighbor_key), navigation:), status: :see_other
  end

  # A shared result can select a locality for this query without changing the visitor's selection.
  def with_search_locality(navigation)
    slug = navigation&.[](:locality_slug)
    return yield unless slug.is_a?(String)

    locality = Locality.find_by(slug:)
    Current.set(locality:, locality_id: locality&.id) { yield }
  end
end
