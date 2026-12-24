# frozen_string_literal: true

module CensusRecords
  # Supplies filter definitions shared by the Census grid, summaries, and Forge.
  class SearchFiltersController < ApplicationController
    include HasCensusDefinition

    # Returns metadata for the requested schedule once its visibility is confirmed.
    def show
      return permission_denied unless can_census?(year)

      respond_to do |format|
        format.json
        format.any { head :not_acceptable }
      end
    end
  end
end
