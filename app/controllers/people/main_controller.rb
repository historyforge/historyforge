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
      no_store if people_locality_fragment? || user_signed_in?
      prepare_detail_cache
      return if render_cached_detail

      # The Forge layout uses the model to offer an editor a link out of the frame.
      @person = Person.find params[:id]
      authorize! :read, @person
      respond_to do |format|
        format.html do
          return render_locality_fragment if people_locality_fragment?

          navigation = search_navigation_context unless params[:forge_view] == '1'
          page = BuildDetailPage.call(
            person: @person,
            census_readable: method(:census_record_readable?),
            ability: current_ability,
            url_options: url_options.except(:_recall),
            navigation:
          )
          @public_detail_document = @detail_cache&.ready?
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

    # A shared page contains no visitor-specific navigation, locality, or flash.
    def cacheable_detail_request?
      !user_signed_in? && request.get? && request.negotiate_mime([Mime[:html]]) == Mime[:html] &&
        !request.headers['Turbo-Frame'] && params[:format].nil? && params[:locality_slug].nil? &&
        params[:id].to_s.match?(/\A[1-9][0-9]*\z/) && request.path_info == person_path(params[:id]) &&
        request.query_parameters.empty? && request.request_parameters.empty? &&
        !Current.locality_id && flash.empty? && !search_navigation_context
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

    def people_locality_fragment?
      request.query_parameters['record_fragment'] == 'localities'
    end

    def render_locality_fragment
      @record_return_path = person_path(@person)
      render partial: 'layouts/detail_localities_frame'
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
