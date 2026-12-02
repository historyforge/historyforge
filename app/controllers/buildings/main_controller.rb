# frozen_string_literal: true

module Buildings
  class MainController < ApplicationController
    include BotDetection
    include FastMemoize
    include AdvancedRestoreSearch
    include RenderCsv
    include SqlInjectionProtection

    AUTH_ACTIONS = {
      new: :create,
      predecessor_options: :create,
      create: :create,
      edit: :update,
      update: :update,
      destroy: :destroy,
      review: :review,
      bulk_review: :review,
    }.freeze
    NAVIGATION_FILTERS = %i[people peopleParams near].freeze

    wrap_parameters format: []
    respond_to :json, only: %i[index show update]
    respond_to :csv, only: :index
    respond_to :html

    skip_before_action :verify_authenticity_token, only: :autocomplete
    before_action :load_building, only: %i[address show edit update destroy review]
    before_action :authorize_action
    before_action :load_buildings, only: %i[index bulk_review]
    before_action :review_building, only: %i[update review]
    before_action :load_residents, only: :show

    def index
      respond_to do |format|
        format.html
        format.csv { render_csv('buildings', Building) }
        format.json do
          if params[:from]
            @search.expanded = true
            navigation = grid_navigation_context(*NAVIGATION_FILTERS)
            render json: BuildingGridTranslator.new(@search).row_data { |id| building_path(id, navigation:) }
          else
            photo_scope = Photograph.accessible_by(current_ability).joins(:file_attachment) if params[:photos] == '1'
            query = ForgeQuery.new(@search, photo_scope: photo_scope, ability: current_ability)
            render plain: query.to_json, content_type: 'application/json'
          end
        end
      end
    end

    def address
      render json: { id: @building.id, address: @building.primary_street_address }
    end

    def autocomplete
      @buildings = Building.joins(:addresses).ransack(street_address_cont: params[:term]).result.limit(5).by_street_address
      render json: @buildings.map { |building|
        {
          id: building.id,
          name: building.name,
          address: building.full_street_address,
          lat: building.lat,
          lon: building.lon,
        }
      }
    end

    def predecessor_options
      building = params[:building_id].present? ? Building.find(params[:building_id]) : Building.new
      authorize! :update, building if building.persisted?
      options = PredecessorOptions.new(building, current_ability, locality_id: params[:locality_id])
      render json: options.search(params[:term])
    end

    def show
      @building = @building.decorate

      respond_to do |format|
        format.html { load_navigation }
        format.json { render json: BuildingSerializer.new(@building) }
        format.any { head :not_acceptable }
      end
    end

    def new
      @building = Building.new
      @building.ensure_primary_address
    end

    def edit
      return if params[:earlier_building_id].blank?

      earlier = Building.accessible_by(current_ability).where(locality_id: @building.locality_id)
                        .where.not(id: @building.id).find_by(id: params[:earlier_building_id])
      return head :not_found unless earlier
      return if @building.incoming_transitions.exists?(predecessor: earlier)

      if earlier.outgoing_transitions.exists?
        flash.now[:notice] = 'The earlier building already has a link to a later building.'
      elsif @building.incoming_transitions.empty?
        @draft_predecessor_group = PredecessorGroup.new(transition_type: 'combination', predecessor_ids: [earlier.id])
      elsif @building.incoming_transitions.exists?(transition_type: 'combination')
        flash.now[:notice] = 'Use Edit building history on the combination below to include the earlier dwelling.'
      else
        flash.now[:notice] = 'This building already has a recorded split. Review its history before choosing a building for the combination.'
      end
    end

    def create
      @building = Buildings::Create.run(building_params, current_user)
      if @building.persisted?
        flash[:notice] = 'Building created.'
        redirect_to @building
      else
        @building.ensure_primary_address
        render_form_with_errors(:new)
      end
    end

    def update
      saved = Buildings::Update.run(@building, building_params)
      if saved
        @building = @building.decorate
        flash[:notice] = 'Building updated.'
        respond_to do |format|
          format.json { render json: BuildingSerializer.new(@building) }
          format.html { redirect_to action: :show }
        end
      else
        render_form_with_errors(:edit)
      end
    end

    def destroy
      if @building.destroy
        flash[:notice] = 'Building deleted.'
        redirect_to action: :index
      else
        flash[:error] = 'Unable to delete building.'
        redirect_to :back
      end
    end

    def review
      if @building.reviewed?
        flash[:notice] = 'Building reviewed.'
        redirect_to @building
      else
        render_form_with_errors(:new)
      end
    end

    def bulk_review
      @search.scoped.to_a.each do |record|
        next if record.reviewed?

        record.review! current_user
      end

      flash[:notice] = 'The census records are marked as reviewed and available for public view.'
      redirect_back fallback_location: { action: :index }
    end

    def photo
      @photo = Photograph.find params[:id]
      redirect_to @photo.file.variant(resize_to_fit: ResizeToFit.call(style: params[:style], device: params[:device]))
    end

    private

    def load_navigation
      navigation_params = grid_navigation_params(*NAVIGATION_FILTERS)
      return unless navigation_params

      search = BuildingSearch.generate(
        params: navigation_params,
        user: current_user,
        creator_scope: creator_search_scope(Building),
      )
      search.expanded = true
      @navigation_neighbors = search.navigation_neighbors(@building.id, unique: true)
    end

    def load_residents
      @building.residents = Buildings::FindResidents.call(
        building: @building,
        year: params[:people],
        filters: params[:peopleParams],
        user: current_user,
      )
    end

    def load_building
      @building = Building.find params[:id]
    end

    def authorize_action
      authorize! action_to_authorize || :read, @building || Building
    end

    def action_to_authorize
      AUTH_ACTIONS[params[:action].to_sym]
    end

    def review_building
      @building.review!(current_user) if wants_to_review_building?
    end

    def wants_to_review_building?
      params[:action] == 'review' || (params[:Review] && can?(:review, @building) && !@building.reviewed?)
    end

    def building_params
      attributes = params.require(:building).permit(
        :name, :description, :stories, :block_number,
        :year_earliest, :year_latest, :year_latest_circa, :year_earliest_circa,
        :lining_type_id, :frame_type_id, :locality_id, :lat, :lon, :architects_list,
        :investigate, :investigate_reason, :notes, :annotations_legacy,
        {
          building_type_ids: [],
          photos_attributes: %i[_destroy id photo year_taken caption],
          addresses_attributes: %i[_destroy id is_primary house_number prefix name suffix city postal_code year],
          annotations_attributes: %i[_destroy id map_overlay_id annotation_text],
          predecessor_groups_attributes: [:transition_type, :effective_year, { predecessor_ids: [] }],
        }
      )
      if @building&.persisted? && attributes.key?(:predecessor_groups_attributes)
        attributes[:predecessor_revision] = params[:building][:predecessor_revision]
      end
      predecessor_ids = PredecessorGroup.from_attributes(attributes[:predecessor_groups_attributes]).flat_map(&:predecessor_ids).uniq
      Building.find(predecessor_ids).each { |predecessor| authorize! :read, predecessor } if predecessor_ids.present?
      attributes
    end

    def load_buildings
      authorize! :read, Building
      @search = BuildingSearch.generate(
        params: search_params, user: current_user, creator_scope: creator_search_scope(Building)
      )
      @search.expanded = true if request.format.csv?
    end

    def search_params
      params.permit!.to_h
    end
  end
end
