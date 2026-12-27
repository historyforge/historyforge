# frozen_string_literal: true

module CensusRecords
  # Serves census records and grids and handles editing and review.
  class MainController < ApplicationController
    include HumanCheck
    before_action :require_human_check, only: :index, if: :accepts_html?
    include AdvancedRestoreSearch
    include HasCensusDefinition
    include CensusFormReturns
    include CachesDetailPage
    include SqlInjectionProtection

    NAVIGATION_FILTERS = SearchCriteria::NAVIGATION_FILTERS

    prepend_before_action :check_access, except: :show
    prepend_around_action :load_settings

    # Renders the schedule landing page or the configured HTML search.
    def index
      authorize! :read, resource_class
      return reject_unsupported_format unless accepts_html?

      @page_title = page_title
      load_census_grid
      response.headers['X-Robots-Tag'] ||= 'noindex' if filtered_list?
    end

    # Serves the authorized historical document. Unsupported formats return an
    # empty 406 without fetching the record or accessing the detail cache.
    # @return [void]
    def show
      serve_detail_page(cache: DetailPageCache, check_access: method(:check_detail_access)) do |public_document|
        record = resource_class.find(params[:id])
        authorize! :read, record
        document = BuildDetailPage.call(
          record:,
          ability: current_ability,
          readable: method(:census_record_readable?),
          public_document:,
          url_options: url_options.except(:_recall)
        )
        response.set_header('X-Robots-Tag', 'noindex, nofollow') unless document.indexable
        document.page
      end
    end

    def new
      authorize! :create, resource_class
      @record = resource_class.new
      @record.set_defaults
      if params[:source_id].present?
        return head :bad_request unless NextCensusRecordAttributes.supports?(params[:continuation])

        source = resource_class.find(params[:source_id])
        authorize! :read, source
        @record.assign_attributes(NextCensusRecordAttributes.call(source, params[:continuation]))
      elsif params[:attributes]
        @record.assign_attributes(prefill_params)
      end
      @record.locality = Locality.first if Locality.count == 1
    end

    def edit
      @navigation_context = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record = resource_class.find params[:id]
      authorize! :update, @record
    end

    def create
      @record = resource_class.new resource_params
      authorize! :create, @record
      @record.created_by = current_user
      if @record.save
        flash[:notice] = 'Census Record saved.'
        after_saved
      else
        render_form_with_errors(:new)
      end
    end

    def update
      @navigation_context = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record = resource_class.find params[:id]
      return confirm_person_match if %w[match person].include?(params[:context])

      authorize! :update, @record
      if @record.update(resource_params)
        flash[:notice] = 'Census Record saved.'
        after_saved
      else
        render_form_with_errors(:edit)
      end
    end

    def destroy
      @record = resource_class.find params[:id]
      authorize! :destroy, @record
      if @record.destroy
        flash[:notice] = 'Census Record deleted.'
        redirect_to census_records_path(**census_route_options)
      else
        flash[:error] = 'Unable to delete census record.'
        redirect_back_from_census_record(@record)
      end
    end

    helper_method :bulk_update_search_token

    private

    def confirm_person_match
      person_id = permitted_census_params(:census_record, [:person_id])[:person_id]
      result = ConfirmPersonMatch.call(
        record: @record, person_id:, ability: current_ability, from_person: params[:context] == 'person'
      )
      if result == :linked
        flash[:notice] = 'Census Record saved.'
        return after_saved
      end

      flash[:error] = case result
                      when :already_linked
                        'This census record is already linked to a person.'
                      when :person_unavailable
                        'The selected Person record is no longer available.'
                      when :invalid
                        "The census record could not be linked. #{@record.errors.full_messages.to_sentence}"
                      end
      redirect_back_from_census_record(@record)
    end

    delegate :search_key, to: :census_definition, private: true

    # Checks schedule visibility before live or cached delivery and preserves
    # the installation-wide robots policy on cache hits.
    def check_detail_access
      check_access
      return if performed?

      response.set_header('X-Robots-Tag', 'noindex, nofollow') if ENV['DISALLOW_INDEXING'] == 'true'
    end

    # @return [DetailPages::Cache::Entry] Snapshot for the canonical Census detail URL.
    def capture_detail_cache(read_only:)
      publication = ENV.values_at('BASE_URL', 'APP_NAME', 'CENSUS_DATA_LICENSE_URL')
      context = [request.base_url, request.script_name, I18n.locale, *publication]
      DetailPageCache.capture(definition: census_definition, id: params[:id], context:, read_only:)
    end

    # @return [Boolean] Whether the request needs the visitor's locality selection.
    def use_locality_context?
      action_name != 'show' || !public_detail_document?
    end

    def filtered_list?
      @search.active? || @search.scope.present? || @search.sort.present? || Current.locality_id.present?
    end

    def restored_search_location(options)
      query = options.except(:action)
      if query.empty?
        census_records_path(**query, **census_route_options)
      else
        census_search_path(**query, **census_route_options)
      end
    end

    # The schedule must be visible even when an individual record is readable.
    def check_access
      permission_denied unless can_census?(year)
    end

    LEGACY_BLANK_VALUES = %w[on nil].freeze

    def resource_params
      fields = census_form_fields
      fields << :person_id if @record
      attributes = permitted_census_params(:census_record, fields)
      attributes.delete(:person_id) if attributes.key?(:person_id) && !can?(:review, @record)
      attributes.each do |field, value|
        next if field == 'person_id' || !LEGACY_BLANK_VALUES.include?(value)

        # Blank radio buttons submit a sentinel, which older clients also send for typed fields.
        input = census_definition.form_fields.options_for(field.to_sym)[:as]
        type = resource_class.type_for_attribute(field).type
        if %i[radio_buttons radio_buttons_other].include?(input) || %i[integer decimal float boolean].include?(type)
          attributes[field] = nil
        end
      end
      attributes
    end

    def prefill_params
      carried_fields = NextCensusRecordAttributes::PREFILL_FIELDS.select { |field| @record.has_attribute?(field) }
      permitted_census_params(:attributes, (census_form_fields - [:ensure_building]) | carried_fields)
    end

    def census_form_fields
      resource_class.census_definition.form_fields.editable_fields - [:person_id]
    end

    def permitted_census_params(key, fields)
      attributes = params.require(key)
      raise ActionController::ParameterMissing, key unless attributes.is_a?(ActionController::Parameters)

      attributes.permit(*fields)
    end

    def after_saved
      if params[:context] == 'person' && @record.person
        redirect_to @record.person
      elsif NextCensusRecordAttributes.supports?(params[:then])
        attributes = NextCensusRecordAttributes.call(@record, params[:then])
        redirect_to new_census_record_path(**census_route_options, attributes:)
      else
        redirect_to polymorphic_path(@record, navigation: @navigation_context)
      end
    end

    def search_params
      grid_search_params(*SearchCriteria::GRID_PARAMETERS)
    end

    def bulk_update_search_token
      filters = @search.s if @search.active?
      locality_id = Current.locality_id unless filters&.key?('locality_id_in')
      return if filters.blank? && @search.scope.blank? && @search.summary_rows.empty? && locality_id.nil?

      criteria = { 's' => filters, 'scope' => @search.scope&.to_s,
                   'summary_rows' => @search.summary_rows, 'locality_id' => locality_id }
      BulkUpdateSearch.token(user: current_user, definition: census_definition, criteria:)
    end

    # Builds a search for a request that has already been authorized to read the census year.
    # @return [CensusRecordSearch]
    def build_census_search
      CensusRecordSearch.generate(
        params: search_params.except(:from, :to), definition: census_definition, user: current_user, creator_scope: creator_search_scope(resource_class)
      )
    end

    def load_census_grid
      @search = build_census_search
      @translator = CensusGridTranslator.new(@search)
    end

    def page_title
      "#{year} US Census Records"
    end
  end
end
