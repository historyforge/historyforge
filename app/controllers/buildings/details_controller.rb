# frozen_string_literal: true

module Buildings
  class DetailsController < ApplicationController
    include CachesDetailPage
    include RecordNavigationContext

    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    wrap_parameters format: []

    # Serves HTML and two JSON views for the Forge: building details and the photograph gallery.
    def show
      fragment = detail_record_fragment
      no_store if fragment || user_signed_in?
      prepare_detail_cache(full_document: standard_detail_document?(fragment) && !filtered_detail?)
      return if render_cached_detail

      @building = Building.find(params[:id])
      authorize! :read, @building
      respond_to do |format|
        format.html { render_html_detail(fragment) }
        format.json { render_json_detail }
        format.any { head :not_acceptable }
      end
    end

    private

    def render_html_detail(fragment)
      case fragment
      when 'localities' then render_locality_fragment
      when 'navigation' then render_navigation_fragment
      else
        render_detail_page { |public_document| detail_page(public_document:) }
      end
    end

    def render_json_detail
      representation = if params[:view] == 'photos'
                         building_gallery_representation
                       else
                         BuildingSerializer.new(@building, evidence: detail_evidence(**detail_filters))
                       end
      render json: representation
    end

    # @return [String] The grid's persisted search key for detail navigation.
    def search_key
      MainController.name
    end

    def cacheable_detail_request?
      return false if Current.locality_id

      cacheable_html_detail_request?(:html, :json)
    end

    # A census or year selection changes the residents shown on the detail page.
    # Other census criteria only apply once a census is selected.
    def filtered_detail?
      params.slice(:people, :census).permit(:people, :census).values.any?(&:present?)
    end

    # Browsers receive a map and crawlers receive nearby building links.
    def capture_detail_cache(read_only:)
      DetailPageCache.capture(id: request.path_parameters[:id], context: [*detail_cache_context, bot?], read_only:)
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

    def detail_filters
      filters = params.permit(*CensusFilters::PARAMETERS).to_h
      census = CensusFilters.new(filters, user: current_user, readable: method(:can_census?),
                                 creator_scope: method(:creator_search_scope))
      definition = census.definition
      { year: filters[:people], census_definition: definition, census_search: census.search(definition) }
    end

    # @return [ShowViewModel] The building page for the current viewer and request.
    def detail_page(public_document:)
      filters = public_document ? {} : detail_filters
      navigation = search_navigation_context unless public_document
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
  end
end
