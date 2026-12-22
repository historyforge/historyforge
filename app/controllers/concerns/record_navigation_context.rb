# frozen_string_literal: true

# Reads explicit criteria from a grid result link and supplies the grid's search key.
module RecordNavigationContext
  extend ActiveSupport::Concern
  private

  # @return [Hash, nil] Explicit grid criteria carried by a result link.
  def explicit_grid_navigation(*additional_keys)
    context = params[:navigation]
    if context.is_a?(ActionController::Parameters) && context[:results] == '1'
      context.slice(:results, :s, :scope, :sort, *additional_keys).to_unsafe_h
    end
  end

  # Detail controllers can use the grid controller's historical session key.
  # @return [String] The key used for the visitor's remembered search.
  def search_key
    self.class.name
  end
end
