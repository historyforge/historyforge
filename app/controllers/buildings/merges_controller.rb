# frozen_string_literal: true

module Buildings
  # Handles the merging of buildings.
  class MergesController < ApplicationController
    before_action :load_and_authorize

    # Previews the direct census links that the authorized merge operates on.
    def new
      @census_records = LoadMergeCensusRecords.call(buildings: [@source, @target])
    end

    def create
      if Buildings::Merge.call(source: @source, target: @target)
        flash[:notice] = 'The merge operation has been performed.'
        redirect_to @target
      else
        flash[:error] = "You can't merge these buildings. They aren't close enough to be the same building."
        redirect_back fallback_location: { action: :new }
      end
    rescue Buildings::Merge::TransitionConflict => error
      flash[:error] = error.message
      redirect_to @target
    end

    private

    def load_and_authorize
      authorize! :merge, Building
      @source = Building.find(params[:merge_id])
      @target = Building.find(params[:building_id])
    end
  end
end
