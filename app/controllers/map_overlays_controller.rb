# frozen_string_literal: true

# Administrators manage historical layers shared by the Forge and MiniForge.
# Store the complete XYZ template (including the publication revision) or WMS URL.
class MapOverlaysController < ApplicationController
  before_action :check_administrator_role

  def index
    @map_overlays = MapOverlay.includes(:localities)
    @map_overlays = @map_overlays.where(localities: { id: Current.locality_id }) if Current.locality_id
  end

  def new
    @map_overlay = MapOverlay.new
  end

  def create
    @map_overlay = MapOverlay.new resource_params
    if @map_overlay.save
      flash[:notice] = 'Added the new map overlay.'
      redirect_to action: :index
    else
      render_form_with_errors(:new)
    end
  end

  def edit
    @map_overlay = MapOverlay.find params[:id]
  end

  def update
    @map_overlay = MapOverlay.find params[:id]
    if @map_overlay.update resource_params
      flash[:notice] = 'Updated the map overlay.'
      redirect_to action: :index

    else
      render_form_with_errors(:edit)
    end
  end

  def destroy
    @map_overlay = MapOverlay.find params[:id]
    if @map_overlay.destroy
      flash[:notice] = 'Deleted the map overlay.'
      redirect_to action: :index
    elsif @map_overlay.check_for_annotations
      flash[:error] = 'Cannot remove with active annotations'
    else
      flash[:error] = "Sorry couldn't do it."
    end
    redirect_to action: :index
  end

  private

  def resource_params
    params.require(:map_overlay).permit(
      :name, :year_depicted, :url, :layers_param, :active, locality_ids: []
    )
  end
end
