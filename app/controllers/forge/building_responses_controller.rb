# frozen_string_literal: true

module Forge
  # Shares the building read boundary for Forge's JSON responses.
  class BuildingResponsesController < ApplicationController
    wrap_parameters format: []

    private

    # @raise [ActiveRecord::RecordNotFound, CanCan::AccessDenied] The building is missing or unreadable.
    def load_readable_building
      @building = Building.find(params[:id])
      authorize! :read, @building
    end
  end
end
