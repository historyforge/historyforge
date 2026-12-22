# frozen_string_literal: true

module People
  class MainController < ApplicationController
    include FastMemoize
    include CachesDetailPage
    include SearchResultNavigation
    include RenderCsv
    include SqlInjectionProtection

    NAVIGATION_FILTERS = [].freeze

    before_action :load_people_search, only: %i[index columns]

    # Serves the authorized search as HTML, CSV, or JSON.
    def index
      @translator = PersonGridTranslator.new(@search)
      respond_to do |format|
        format.html
        format.json do
          navigation = grid_navigation_context
          render json: @translator.row_data { |id| person_path(id, navigation:) }
        end
        format.csv do
          render_csv(
            'people', Person, path: download_people_csv_path, retry_path: people_path(format: :csv),
            values_for: SearchFields.method(:values)
          )
        end
        format.any { head :not_acceptable }
      end
    end

    def autocomplete
      people = Person.name_fuzzy_matches(params[:term])
                     .limit(10)
                     .preload(:names)
      data = people.map do |person|
        {
          id: person.id,
          years: person.years,
          birth_year: person.birth_year,
          death_year: person.death_year,
          name: person.name,
          see_names: person.names.map(&:name),
          sex: person.sex,
        }
      end
      render json: data
    end

    # Renders the HTML detail page for a readable Person. The versioned API serves JSON.
    def show
      fragment = detail_record_fragment
      no_store if fragment || user_signed_in?
      prepare_detail_cache(full_document: standard_detail_document?(fragment))
      return if render_cached_detail

      # The Forge layout uses the model to offer an editor a link out of the frame.
      @person = Person.find params[:id]
      authorize! :read, @person
      respond_to do |format|
        format.html do
          case fragment
          when 'localities' then return render_locality_fragment
          when 'navigation' then return render_navigation_fragment
          end

          @public_detail_document = @detail_cache&.ready?
          navigation = search_navigation_context unless @public_detail_document || params[:forge_view] == '1'
          page = BuildDetailPage.call(
            person: @person,
            census_readable: method(:census_record_readable?),
            ability: current_ability,
            url_options: url_options.except(:_recall),
            navigation:
          )
          request.session_options[:skip] = true if @public_detail_document
          locals = { page: }
          render :show, locals: locals unless render_detail_cache_miss(locals:)
        end
        format.any { head :not_acceptable }
      end
    end

    def new
      authorize! :create, Person
      @person = Person.new
      @person.names.build(is_primary: true)
    end

    def edit
      @person = Person.find params[:id]
      authorize! :update, @person
    end

    def create
      @person = Person.new resource_params
      authorize! :create, @person
      if @person.save
        flash[:notice] = 'Person created.'
        redirect_to @person
      else
        render_form_with_errors(:new)
      end
    end

    def update
      @person = Person.find params[:id]
      authorize! :update, @person
      if @person.update resource_params
        flash[:notice] = 'Person updated.'
        redirect_to @person
      else
        render_form_with_errors(:edit)
      end
    end

    def destroy
      @person = Person.find params[:id]
      authorize! :destroy, @person
      if @person.destroy
        flash[:notice] = 'Person deleted.'
        redirect_to action: :index
      else
        flash[:error] = 'Unable to delete person.'
        redirect_to :back
      end
    end

    private

    def cacheable_detail_request?
      canonical_public_detail_request?(path: person_path(request.path_parameters[:id]), formats: [Mime[:html]])
    end

    def capture_detail_cache
      context = [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL']]
      DetailPageCache.capture(id: params[:id], context:)
    end

    def detail_cache_suspended? = DetailPageCache.suspended?

    # Apply the same record authorization as an uncached HTML request.
    def authorize_cached_detail!
      authorize! :read, Person.uncached { Person.find(params[:id]) }
    end

    def report_detail_cache(status)
      response.set_header('X-HistoryForge-People-Cache', status)
      Rails.logger.info("People detail cache status=#{status}")
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      render partial: 'layouts/person_locality_menu',
             locals: { localities: LocalityPicker.entries, active_locality: Current.locality_id,
                       return_path: person_path(@person, navigation:) }
    end

    def render_navigation_fragment
      navigation = search_navigation_context
      render partial: 'layouts/detail_navigation_frame',
             locals: { frame_id: 'person-record-navigation',
                       previous_path: previous_person_path(@person, navigation:),
                       next_path: next_person_path(@person, navigation:) }
    end

    def load_people_search
      authorize! :read, Person
      @search = PersonSearch.generate(
        params: search_params, user: current_user, creator_scope: creator_search_scope(Person)
      )
    end

    def navigation_search(navigation)
      PersonSearch.generate(params: navigation, user: current_user, creator_scope: creator_search_scope(Person))
    end

    def navigation_detail_path(id, navigation: nil)
      person_path(id, navigation:)
    end

    def search_params
      grid_search_params
    end

    def resource_class
      Person
    end

    helper_method :resource_class

    def resource_params
      params.require(:person).permit :first_name, :last_name, :middle_name, :ever_enslaved,
                                     :sex, :race, :name_prefix, :name_suffix,
                                     :birth_year, :is_birth_year_estimated,
                                     :death_year, :is_death_year_estimated,
                                     :pob, :is_pob_estimated, :notes, :description,
                                     names_attributes: %i[_destroy id first_name last_name],
                                     locality_ids: []
    end
  end
end
