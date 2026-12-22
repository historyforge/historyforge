# frozen_string_literal: true

module Buildings
  class MainController < ApplicationController
    include FastMemoize
    include CachesDetailPage
    include SearchResultNavigation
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
    CENSUS_FILTERS = [:people, :census, :peopleScope, { peopleParams: {}, summary_rows: {} }, :peopleParams].freeze
    NAVIGATION_FILTERS = %i[people census peopleParams peopleScope summary_rows near].freeze

    wrap_parameters format: []
    respond_to :json, only: %i[index show update]
    respond_to :csv, only: :index
    respond_to :html

    skip_before_action :verify_authenticity_token, only: :autocomplete
    before_action :load_building, only: %i[address edit update destroy review]
    before_action :authorize_action, except: %i[show previous next]
    before_action :load_buildings, only: %i[index columns bulk_review]
    before_action :review_building, only: %i[update review]

    # Serves the authorized search as HTML, CSV, or JSON.
    def index
      respond_to do |format|
        format.html
        format.csv do
          @search.expanded = true
          render_csv(
            'buildings', Building, path: download_buildings_csv_path, retry_path: buildings_path(format: :csv),
            values_for: SearchFields.method(:values)
          )
        end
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
        format.any { head :not_acceptable }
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

    # Serves HTML and two JSON views for the Forge: building details and the photograph gallery.
    def show
      fragment = detail_record_fragment
      no_store if fragment || user_signed_in?
      prepare_detail_cache(full_document: standard_detail_document?(fragment) && !filtered_detail?)
      return if render_cached_detail

      load_building
      authorize_action
      respond_to do |format|
        format.html do
          case fragment
          when 'localities' then return render_locality_fragment
          when 'navigation' then return render_navigation_fragment
          end

          @public_detail_document = @detail_cache&.ready?
          request.session_options[:skip] = true if @public_detail_document
          locals = { page: detail_page }
          render :show, locals: locals unless render_detail_cache_miss(locals:)
        end
        format.json do
          if params[:view] == 'photos'
            render json: building_gallery_representation
          else
            render json: BuildingSerializer.new(@building, evidence: detail_evidence(**detail_filters))
          end
        end
        format.any { head :not_acceptable }
      end
    end

    def new
      @building = Building.new
      @building.ensure_primary_address
      prepare_history_form
    end

    def edit
      prepare_history_form
    end

    def create
      @building = Building.new(created_by: current_user)
      if save_building
        flash[:notice] = 'Building created.'
        redirect_to @building
      else
        @building.ensure_primary_address
        render_building_form_error(:new)
      end
    end

    def update
      if save_building
        flash[:notice] = 'Building updated.'
        respond_to do |format|
          format.json { render json: BuildingSerializer.new(@building, evidence: detail_evidence) }
          format.html { redirect_to action: :show }
        end
      else
        render_building_form_error(:edit)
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
        render_building_form_error(:new)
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
      authorize! :read, @photo
      redirect_to @photo.file.variant(resize_to_fit: ResizeToFit.call(style: params[:style], device: params[:device]))
    end

    private

    def cacheable_detail_request?
      return false if Current.locality_id

      canonical_public_detail_request?(path: building_path(request.path_parameters[:id]), formats: [Mime[:html], Mime[:json]])
    end

    # A census or year selection changes the residents shown on the detail page.
    # Other census criteria only apply once a census is selected.
    def filtered_detail?
      params.slice(:people, :census).permit(:people, :census).values.any?(&:present?)
    end

    # Browsers receive a map and crawlers receive nearby building links.
    def capture_detail_cache
      DetailPageCache.capture(id: params[:id], context: [*detail_cache_context, bot?])
    end

    def detail_cache_suspended? = DetailPageCache.suspended?

    # Check the requested building on the primary before returning stored HTML.
    def authorize_cached_detail!
      authorize! :read, Building.uncached { Building.find(params[:id]) }
    end

    def report_detail_cache(status)
      response.set_header('X-HistoryForge-Buildings-Cache', status)
      Rails.logger.info("Buildings detail cache status=#{status}")
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record_return_path = building_path(@building, navigation:)
      render partial: 'layouts/detail_localities_frame'
    end

    def render_navigation_fragment
      navigation = search_navigation_context
      render partial: 'layouts/detail_navigation_frame',
             locals: { frame_id: 'building-record-navigation',
                       previous_path: previous_building_path(@building, navigation:),
                       next_path: next_building_path(@building, navigation:) }
    end

    def resource_class
      Building
    end

    def navigation_search(navigation)
      build_search(navigation).tap { |search| search.expanded = true }
    end

    def navigation_detail_path(id, navigation: nil)
      building_path(id, navigation:)
    end

    def detail_filters
      filters = params.permit(*CENSUS_FILTERS).to_h
      definition = selected_census(filters)
      { year: filters[:people], census_definition: definition, census_search: mapped_census_search(filters, definition) }
    end

    # @return [ShowViewModel] The building page for the current viewer and request.
    def detail_page
      filters = @public_detail_document ? {} : detail_filters
      navigation = search_navigation_context unless @public_detail_document
      BuildDetailPage.call(
        building: @building, user: current_user, ability: current_ability, people_visible: can_people?,
        map_locality_id: Current.locality_id, url_options: url_options.except(:_recall), navigation:, **filters
      )
    end

    # @return [LoadEvidence] Census and related records scoped to the current viewer and filters.
    def detail_evidence(**filters)
      LoadEvidence.new(building: @building, user: current_user, ability: current_ability, **filters)
    end

    # @return [BuildingGallerySerializer] Gallery data scoped to readable photographs and buildings.
    def building_gallery_representation
      gallery = LoadGallery.call(building: @building, ability: current_ability)
      BuildingGallerySerializer.new(@building, **gallery, ability: current_ability, routes: self)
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

    # Builds editor state after assignment so failed submissions retain their fields.
    def prepare_history_form
      @history_form = HistoryForm.new(
        building: @building, ability: current_ability, split_origin: @submitted_split,
        combination_groups: @submitted_combinations, destination: @submitted_destination, revision: @submitted_revision
      )
    end

    def render_building_form_error(action)
      prepare_history_form
      render_form_with_errors(action)
    end

    def save_building
      attributes = building_params
      @submitted_split = attributes.delete(:split_origin)&.to_h&.symbolize_keys
      @submitted_combinations = attributes.delete(:combinations)&.values&.map { |group| group.to_h.symbolize_keys }
      @submitted_destination = attributes.delete(:combination_destination)&.to_h&.symbolize_keys
      @submitted_revision = attributes.delete(:history_revision)

      ids = Array(@submitted_combinations).flat_map { |group| Array(group[:building_ids]) }
      if @submitted_split
        ids << @submitted_split[:parent_id]
        attributes = attributes.except(:parent_id, :hive_year)
      else
        ids << attributes[:parent_id]
      end
      ids << @submitted_destination[:building_id] if @submitted_destination
      Building.where(id: ids.compact_blank).each { |record| authorize! :read, record }
      Save.run(@building, attributes, split_origin: @submitted_split, combinations: @submitted_combinations,
                                     combination_destination: @submitted_destination, history_revision: @submitted_revision)
    end

    def building_params
      params.require(:building).permit(
        :name, :description, :stories, :block_number,
        :year_earliest, :year_latest, :year_latest_circa, :year_earliest_circa,
        :lining_type_id, :frame_type_id, :locality_id, :lat, :lon, :architects_list,
        :investigate, :investigate_reason, :notes, :annotations_legacy, :history_revision, :parent_id, :hive_year,
        {
          building_type_ids: [],
          split_origin: %i[parent_id year],
          combination_destination: %i[building_id year],
          combinations: [:year, { building_ids: [] }],
          photos_attributes: %i[_destroy id photo year_taken caption],
          addresses_attributes: %i[_destroy id is_primary house_number prefix name suffix city postal_code year],
          annotations_attributes: %i[_destroy id map_overlay_id annotation_text],
        }
      )
    end

    def load_buildings
      authorize! :read, Building
      @search = build_search(search_params)
    end

    def build_search(filters)
      definition = selected_census(filters)
      BuildingSearch.generate(
        params: definition ? filters.merge(people: definition.year) : filters,
        user: current_user, creator_scope: creator_search_scope(Building),
        census_search: mapped_census_search(filters, definition)
      )
    end

    # Year-only map links identify federal censuses. An explicit ID takes precedence.
    # @return [CensusDefinition, nil] The visible schedule selected for the map.
    def selected_census(filters)
      if filters[:census].present?
        definition = CensusRegistry.find(filters[:census])
        raise ActiveRecord::RecordNotFound unless definition && can_census?(definition.year)

        return definition
      end

      year = filters[:people].to_s.to_i
      CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year) if can_census?(year)
    end

    def mapped_census_search(filters, definition)
      return unless definition

      scope = filters[:peopleScope] if %w[unhoused unreviewed unmatched].include?(filters[:peopleScope])
      CensusRecordSearch.generate(
        definition:, user: current_user, creator_scope: creator_search_scope(definition.model),
        params: { s: BuildingSearch.parse_params(filters[:peopleParams]), scope:, summary_rows: filters[:summary_rows] }
      )
    end

    def search_params
      grid_search_params(*CENSUS_FILTERS, :near, :buildingParams, { buildingParams: {} })
    end
  end
end
