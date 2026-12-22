# frozen_string_literal: true

# Resolves navigation criteria for detail links and directional redirects.
# Grid controllers own restoring and recording searches.
module RecordNavigationContext
  extend ActiveSupport::Concern
  include BotDetection

  private

  # @return [Hash, nil] Link criteria, with saved criteria promoted to explicit
  #   navigation so subsequent clicks are independent of changes in other tabs.
  def search_navigation_context
    return if bot?

    context = explicit_grid_navigation(*self.class::NAVIGATION_FILTERS) || saved_grid_navigation
    return unless context && (context[:scope].nil? || context[:scope].is_a?(String))

    context.merge(results: '1')
  end

  # @return [Hash, nil] Explicit grid criteria carried by a result link.
  def explicit_grid_navigation(*additional_keys)
    context = params[:navigation]
    if context.is_a?(ActionController::Parameters) && context[:results] == '1'
      context.slice(:results, :s, :scope, :sort, *additional_keys).to_unsafe_h
    end
  end

  # @return [Hash, nil] Saved criteria usable for grid navigation for this visitor and grid.
  def saved_grid_navigation
    ExtractNavigationParams.call(user: current_user, session:, search_key:)
  end

  # Detail controllers can use the grid controller's historical session key.
  # @return [String] The key used for the visitor's remembered search.
  def search_key
    self.class.name
  end
end
