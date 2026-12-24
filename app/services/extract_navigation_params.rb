# frozen_string_literal: true

# Reads the last search on a bare record navigation click, excluding display preferences.
class ExtractNavigationParams
  # @param user [User, nil] The account that owns the saved search, if signed in.
  # @param session [ActionDispatch::Request::Session] The anonymous visitor's saved searches.
  # @param search_key [String] The key identifying the grid.
  # @param filters [Array<Symbol>] Additional criteria the grid can remember across visits.
  # @return [Hash, nil] The remembered filters, scope, and sort.
  def self.call(user:, session:, search_key:, filters:)
    stored = if user
               user.search_params.find_by(model: search_key)&.params
             else
               session[:searches]&.dig(search_key)
             end
    stored&.deep_symbolize_keys&.slice(:s, :scope, :sort, *filters)&.compact_blank&.presence
  end
end
