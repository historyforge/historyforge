# frozen_string_literal: true

module People
  class MainController < ApplicationController
    include CachesDetailPage
    include AdvancedRestoreSearch
    include SqlInjectionProtection

    NAVIGATION_FILTERS = [].freeze

    # Restores and configures the HTML People list.
    def index
      return reject_unsupported_format unless accepts_html?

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
      serve_detail_page(cache: DetailPageCache) do
        person = BuildDetailPage.find_person(params[:id])
        authorize! :read, person
        BuildDetailPage.call(
          person:,
          census_readable: method(:census_record_readable?),
          ability: current_ability,
          url_options: url_options.except(:_recall)
        )
      end
    end

    # Renders the authorized form for a new Person and optional name variants.
    def new
      authorize! :create, Person
      @person = Person.new
      @editable_names = []
    end

    def edit
      @person = Person.find params[:id]
      authorize! :update, @person
      @editable_names = @person.variant_names
    end

    def create
      @person = Person.new resource_params
      authorize! :create, @person
      if @person.save
        flash[:notice] = 'Person created.'
        redirect_to @person
      else
        @editable_names = @person.names.to_a
        render_form_with_errors(:new)
      end
    end

    # Checks that submitted variant IDs are still editable under the same Person lock as Census linking.
    def update
      @person = Person.find params[:id]
      authorize! :update, @person
      attributes = resource_params
      saved = @person.with_lock(requires_new: true) do
        @editable_names = @person.variant_names
        unless editable_variant_ids?(attributes[:names_attributes])
          @person.errors.add(:base, 'This name is no longer an editable variant.')
          next false
        end

        # Collection setters can write before validation, so roll back the locked transaction on failure.
        raise ActiveRecord::Rollback unless @person.update(attributes)

        true
      end
      if saved
        flash[:notice] = 'Person updated.'
        redirect_to @person
      else
        # Keep submitted rows visible when their edits now duplicate another name.
        @editable_names += @person.names.target.select(&:new_record?)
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

    # Accepts the collection shapes supported by Rails nested attributes.
    # @param attributes [ActionController::Parameters, Array<ActionController::Parameters>, nil]
    # @return [Boolean] Whether every submitted ID names a currently editable variant.
    def editable_variant_ids?(attributes)
      rows = case attributes
             when nil then []
             when Array then attributes
             else attributes.key?(:id) ? [attributes] : attributes.values
             end
      submitted_ids = rows.filter_map { |row| row[:id].presence&.to_s }
      (submitted_ids - @editable_names.map { |name| name.id.to_s }).empty?
    end

    def search_params
      grid_search_params.except(:from, :to)
    end

    def resource_params
      params.require(:person).permit :first_name, :last_name, :middle_name, :ever_enslaved,
                                     :sex, :race, :name_prefix, :name_suffix,
                                     :birth_year, :is_birth_year_estimated,
                                     :death_year, :is_death_year_estimated,
                                     :pob, :is_pob_estimated, :notes, :description,
                                     names_attributes: %i[_destroy id] + Person::NAME_VARIANT_ATTRIBUTES,
                                     locality_ids: []
    end
  end
end
