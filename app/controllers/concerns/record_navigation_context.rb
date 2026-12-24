# frozen_string_literal: true

# Separates criteria carried by grid links from criteria remembered for future visits.
module RecordNavigationContext
  extend ActiveSupport::Concern

  included do
    helper_method :detail_navigation_params
  end

  private

  # @return [Hash, nil] Explicit criteria for personalized pages. Shared navigation uses bare links.
  def detail_navigation_params
    explicit_grid_navigation(*self.class::NAVIGATION_FILTERS) unless @public_detail_document
  end


  # @return [Hash, nil] Explicit grid criteria carried by a result link.
  def explicit_grid_navigation(*additional_keys)
    context = params[:navigation]
    if context.is_a?(ActionController::Parameters) && context[:results] == '1'
      context.slice(:results, :s, :scope, :sort, *additional_keys).to_unsafe_h
    end
  end

  # @return [Array<Symbol>] Additional grid criteria that can be remembered across visits.
  # Locality in the URL applies to that visit. Locality filters nested in :s can be remembered.
  def remembered_navigation_filters
    self.class::NAVIGATION_FILTERS.excluding(:locality_slug)
  end

  # Detail controllers can use the grid controller's historical session key.
  # @return [String] The key used for the visitor's remembered search.
  def search_key
    self.class.name
  end
end
