# frozen_string_literal: true

module Forge
  # Serves the standalone building photo gallery and its nearby links.
  class BuildingPhotosController < BuildingResponsesController
    before_action :no_store, if: :user_signed_in?
    before_action :load_readable_building

    # Scopes both photographs and nearby buildings to the viewer's read access.
    def show
      gallery = Buildings::LoadGallery.call(building: @building, ability: current_ability)
      render json: BuildingGallerySerializer.new(@building, **gallery, ability: current_ability, routes: self)
    end
  end
end
