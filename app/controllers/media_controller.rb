# frozen_string_literal: true

class MediaController < ApplicationController
  include BotDetection
  include SqlInjectionProtection
  include Devise::Controllers::StoreLocation
  before_action :normalize_search_query, except: :review
  before_action :store_location!, only: :new
  before_action :load_parent
  before_action :validate_search_filters, only: :index
  include RestoreSearch

  class_attribute :model_class
  class_attribute :model_association
  class_attribute :plain_query_scope, default: :full_text_search

  helper_method :what, :model_class

  # Lists readable media as HTML, within the route's parent association when nested.
  def index
    readable = scoped_model.accessible_by(current_ability, :read)
    @search = MediaSearch.ransack(readable, params[:q], ability: current_ability)
    @assets = @search.result
                     .order(:id)
                     .page(params[:page] || 1)
                     .per(20)
                     .includes(:people, buildings: :addresses)
  end

  # Renders the readable media record in its current association scope.
  def show
    @asset = scoped_model.includes(:people, buildings: :addresses).find(params[:id])
    authorize! :read, @asset
  end

  # Opens the contribution form after sign-in and create authorization.
  # A nested form starts with the parent association selected.
  def new
    @asset = scoped_model.new
    authorize! :create, @asset

    if @building
      @asset.buildings << @building
      @asset.latitude = @building.latitude
      @asset.longitude = @building.longitude
    elsif @person
      @asset.people << @person
    end
  end

  def edit
    @asset = scoped_model.includes(buildings: :addresses).find(params[:id])
    authorize! :update, @asset
  end

  def create
    @asset = scoped_model.new resource_params
    @asset.created_by = current_user
    authorize! :create, @asset
    @asset.buildings.each { |building| authorize! :read, building }
    if @asset.save
      flash[:notice] = "The #{what} has been uploaded and saved."
      perform_redirect
    else
      render_form_with_errors(:edit)
    end
    @asset.process
  end

  def update
    @asset = scoped_model.find(params[:id])
    if save_updates
      flash[:notice] = "The #{what} has been updated."
      perform_redirect
    else
      render_form_with_errors(:edit)
    end
  end

  def destroy
    @asset = scoped_model.find params[:id]
    authorize! :destroy, @asset
    if @asset.destroy
      flash[:notice] = "The #{what} has been deleted."
      redirect_to @building || @person || { action: :index }
    else
      flash[:error] = "Sorry we could not delete the #{what}."
      render_html_template action: :show
    end
  end

  # Publishes an asset in the route's scope, preserving any previously committed review.
  def review
    @asset = scoped_model.find(params[:id])
    authorize! :review, @asset
    @asset.with_lock { @asset.review!(current_user) }
    if @asset.reviewed?
      flash[:notice] = "The #{what} is marked as reviewed and open to the public."
    else
      flash[:error] = "Unable to mark the #{what} as reviewed."
    end
    redirect_back_or_to @asset
  end

  private

  def perform_redirect
    if @building
      redirect_to building_path(@building, anchor: "#{@asset.class.name.downcase}_#{@asset.id}")
    elsif @person
      redirect_to person_path(@person, anchor: "#{@asset.class.name.downcase}_#{@asset.id}")
    else
      redirect_to @asset
    end
  end

  # Save the requested form for a visitor to resume after sign-in. Anonymous
  # crawlers get no redirect or saved destination, even for a known form URL.
  def store_location!
    return if user_signed_in?

    if bot?
      no_store
      return head :not_found
    end

    store_location_for(:user, request.fullpath)
    flash[:error] = 'Please sign in or create a HistoryForge account first.'
    redirect_to(new_user_session_path)
  end

  def what
    @what ||= model_class.model_name.human
  end

  def normalize_search_query
    query = params[:q]
    case query
    when String
      params[:q] = { plain_query_scope => query }
    when nil, ActionController::Parameters
      return
    else
      head :bad_request
    end
  end

  # Reject malformed search terms before RestoreSearch can save them to the session.
  def validate_search_filters
    head :bad_request unless MediaSearch.valid_filters?(params[:q])
  end

  # Direct requests to nested media routes must be able to read the parent.
  # @raise [ActiveRecord::RecordNotFound, CanCan::AccessDenied] The parent is missing or unreadable.
  def load_parent
    if params[:person_id]
      @person = Person.find params[:person_id]
      authorize! :read, @person
      @scoped_model = @person.public_send(model_association)
    elsif params[:building_id]
      @building = Building.find params[:building_id]
      authorize! :read, @building
      @scoped_model = @building.public_send(model_association)
    else
      @scoped_model = model_class
    end
  end

  attr_reader :scoped_model

  # Serializes media edits so the hidden links are read from the current association.
  # @return [Boolean, nil] Whether the update committed, or nil after validation rollback.
  def save_updates
    @asset.with_lock do
      authorize! :update, @asset
      attributes = resource_params
      preserve_hidden_building_links(attributes)
      raise ActiveRecord::Rollback unless @asset.update(attributes)

      true
    end
  end

  # An editor can replace visible links. Existing hidden links are absent from the form
  # and carry forward, while every submitted link requires read access.
  # @param attributes [ActionController::Parameters] The permitted update parameters, modified in place.
  def preserve_hidden_building_links(attributes)
    return unless attributes.key?(:building_ids)

    buildings = Building.find(attributes.delete(:building_ids).compact_blank)
    buildings.each { |building| authorize! :read, building }
    hidden = @asset.buildings.reject { |building| can?(:read, building) }
    attributes[:buildings] = buildings + hidden
  end

  def resource_params
    params
      .require(model_class.model_name.param_key).permit :file, :description, :caption,
                                                        { building_ids: [], person_ids: [] },
                                                        :latitude, :longitude,
                                                        :date_text, :date_start, :date_end, :date_type,
                                                        :location, :identifier,
                                                        :notes,
                                                        :date_year, :date_month, :date_day,
                                                        :date_year_end,
                                                        :date_month_end,
                                                        :date_day_end,
                                                        :remote_url
  end
end
