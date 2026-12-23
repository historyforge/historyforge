# frozen_string_literal: true

module Buildings
  # Supplies readable, address-ordered building suggestions for media forms.
  class AutocompleteController < ApplicationController
    def index
      authorize! :read, Building
      buildings = Building.accessible_by(current_ability)
                          .joins(:addresses)
                          .ransack(street_address_cont: params[:term])
                          .result
                          .by_street_address
                          .order(:id)
                          .limit(5)
                          .preload(:addresses)
      suggestions = buildings.map do |building|
        {
          id: building.id,
          name: building.name,
          address: building.full_street_address,
          lat: building.lat,
          lon: building.lon,
        }
      end
      render json: suggestions
    end
  end
end
