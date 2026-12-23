# frozen_string_literal: true

module Buildings
  # Serves building pages, search results, and editor submissions.
  class MainController < ApplicationController
    include CachesDetailPage
    include AdvancedRestoreSearch
    include SqlInjectionProtection

    NAVIGATION_FILTERS = SearchCriteria::NAVIGATION_FILTERS

    wrap_parameters format: []

    # Restores and configures the HTML Buildings list.
    def index
      authorize! :read, Building
      return head :not_acceptable unless request.negotiate_mime([Mime[:html]]) == Mime[:html]

      filters = grid_search_params(*SearchCriteria::GRID_PARAMETERS).except(:from, :to)
      @search = search_criteria(filters).buildings(list_ability: current_ability)
    end

    # Builds the authorized HTML page with the requested map and resident evidence.
    def show
      serve_detail_page(cache: DetailPageCache) do
        building = Building.find(params[:id])
        authorize! :read, building
        BuildDetailPage.call(
          building:,
          user: current_user,
          ability: current_ability,
          people_visible: can_people?,
          map_locality_id: Current.locality_id,
          url_options: url_options.except(:_recall),
          **detail_filters
        )
      end
    end

    def new
      authorize! :create, Building
      @building = Building.new
      @building.ensure_primary_address
      prepare_history_form
    end

    def edit
      @building = Building.find(params[:id])
      authorize! :update, @building
      prepare_history_form
    end

    def create
      authorize! :create, Building
      @building = Building.new(created_by: current_user)
      if save_building
        flash[:notice] = 'Building created.'
        redirect_to @building
      else
        @building.ensure_primary_address
        render_building_form_error(:new)
      end
    end

    # Saves edits and returns the updated building payload for the MiniForge map.
    def update
      @building = Building.find(params[:id])
      authorize! :update, @building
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
      @building = Building.find(params[:id])
      authorize! :destroy, @building
      if @building.destroy
        flash[:notice] = 'Building deleted.'
        redirect_to action: :index
      else
        flash[:error] = 'Unable to delete building.'
        redirect_to :back
      end
    end

    private

    # Selected localities change the map. Census filters change the residents shown.
    def public_detail_document?
      super && !Current.locality_id && !filtered_detail?
    end

    # A census or year selection changes the residents shown on the detail page.
    # Other census criteria only apply once a census is selected.
    def filtered_detail?
      params.slice(:people, :census).permit(:people, :census).values.any?(&:present?)
    end

    # @return [Hash] Keyword options for loading Census evidence when a schedule is selected.
    def detail_filters
      return {} unless filtered_detail?

      filters = params.permit(*SearchCriteria::CENSUS_PARAMETERS).to_h
      search_criteria(filters).evidence_options
    end

    # @return [LoadEvidence] Unfiltered building evidence scoped to the editor's read access.
    def detail_evidence
      LoadEvidence.new(building: @building, user: current_user, ability: current_ability)
    end

    def resource_class
      Building
    end

    # Builds editor state after assignment so failed submissions retain their fields.
    def prepare_history_form
      @history_form = HistoryForm.new(building: @building, ability: current_ability, submission: @submission)
    end

    def render_building_form_error(action)
      prepare_history_form
      render_form_with_errors(action)
    end

    def save_building
      reviewer = nil
      if params[:commit] == 'Review'
        authorize! :review, @building
        reviewer = current_user
      end

      @submission = HistorySubmission.new(building_params)
      @submission.save(@building, ability: current_ability, reviewer:)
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

    def search_criteria(filters)
      SearchCriteria.new(filters, user: current_user, readable: method(:can_census?),
                         creator_scope: method(:creator_search_scope))
    end
  end
end
