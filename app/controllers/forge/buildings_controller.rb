# frozen_string_literal: true

module Forge
  # Serves map markers and selected building data.
  class BuildingsController < BuildingResponsesController
    include GridSearchParameters
    include SqlInjectionProtection

    before_action :no_store, only: :show, if: :user_signed_in?
    before_action :load_readable_building, only: %i[show address]

    # Returns map results, optionally restricted to buildings with readable photographs.
    def index
      authorize! :read, Building
      filters = grid_search_params(*Buildings::SearchCriteria::GRID_PARAMETERS)
      search = search_criteria(filters).buildings
      photo_scope = Photograph.accessible_by(current_ability).joins(:file_attachment) if params[:photos] == '1'
      query = ForgeQuery.new(search, photo_scope:, ability: current_ability)
      render plain: query.to_json, content_type: 'application/json'
    end

    # Renders the selected building with evidence for the current census filters.
    def show
      filters = params.permit(*Buildings::SearchCriteria::CENSUS_PARAMETERS).to_h
      evidence = Buildings::LoadEvidence.new(building: @building, user: current_user, ability: current_ability,
                                             **search_criteria(filters).evidence_options)
      render json: BuildingSerializer.new(@building, evidence:)
    end

    # Returns the primary street address for the selected marker.
    def address
      render json: { id: @building.id, address: @building.primary_street_address }
    end

    private

    def search_criteria(filters)
      Buildings::SearchCriteria.new(filters, user: current_user, readable: method(:can_census?),
                                    creator_scope: method(:creator_search_scope))
    end
  end
end
