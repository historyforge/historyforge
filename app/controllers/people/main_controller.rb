# frozen_string_literal: true

module People
  class MainController < ApplicationController
    include CachesDetailPage

    # Deny the list before AdvancedRestoreSearch can redirect or save criteria.
    before_action :require_people_visibility, only: :index

    include AdvancedRestoreSearch
    include SqlInjectionProtection

    NAVIGATION_FILTERS = [].freeze

    # Restores and configures the HTML People list.
    def index
      return head :not_acceptable unless request.negotiate_mime([Mime[:html]]) == Mime[:html]

      authorize! :read, Person
      @search = PersonSearch.generate(
        params: search_params,
        user: current_user,
        creator_scope: creator_search_scope(Person)
      )
      @translator = PersonGridTranslator.new(@search)
    end

    # Serves the authorized HTML detail document. The page builder runs on live renders.
    def show
      serve_detail_page(cache: DetailPageCache, check_access: method(:require_people_visibility)) do
        person = Person.find(params[:id])
        authorize! :read, person
        BuildDetailPage.call(
          person:,
          census_readable: method(:census_record_readable?),
          ability: current_ability,
          url_options: url_options.except(:_recall)
        )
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

    def search_params
      grid_search_params.except(:from, :to)
    end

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
