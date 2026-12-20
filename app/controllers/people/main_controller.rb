# frozen_string_literal: true

module People
  class MainController < ApplicationController
    include FastMemoize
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
          render_csv('people', Person, path: download_people_csv_path, retry_path: people_path(format: :csv))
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

    # Renders the readable Person identified by the numeric portion of the URL.
    # The optional slug can outlive corrections to the person’s name.
    def show
      id = DescriptiveRecordUrl.record_id(params[:id])
      raise ActiveRecord::RecordNotFound unless id

      @person = Person.find(id)
      authorize! :read, @person
      respond_to do |format|
        format.html do
          load_representation
          @navigation_context = search_navigation_context unless params[:forge_view] == '1'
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

    def load_people_search
      authorize! :read, Person
      @search = PersonSearch.generate(
        params: search_params, user: current_user, creator_scope: creator_search_scope(Person)
      )
    end

    def load_representation
      evidence = LoadCensusEvidence.call(person: @person, readable: method(:census_record_readable?))
      @visible_census_records = evidence.census_records.sort_by { |record| [record.year, record.id] }
      @visible_census_households = evidence.census_households
      ActiveRecord::Associations::Preloader.new(records: @visible_census_records, associations: %i[building locality]).call
      @person_representation = PersonSerializer.new(
        @person,
        **evidence.to_h,
        url_options: url_options.except(:_recall)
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
