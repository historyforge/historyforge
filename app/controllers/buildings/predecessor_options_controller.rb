# frozen_string_literal: true

module Buildings
  # Supplies readable candidates for the building history form's selected locality.
  class PredecessorOptionsController < ApplicationController
    def index
      authorize! :create, Building
      building = params[:building_id].present? ? Building.find(params[:building_id]) : Building.new
      authorize! :update, building if building.persisted?

      options = PredecessorOptions.new(building, current_ability, locality_id: params[:locality_id])
      render json: options.search(params[:term])
    end
  end
end
