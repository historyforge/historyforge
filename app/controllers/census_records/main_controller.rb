# frozen_string_literal: true

require 'csv'

# Base class for census record CRUD actions.
module CensusRecords
  class MainController < ApplicationController
    include FastMemoize
    include CensusRoute
    include SearchResultNavigation
    include RenderCsv
    include SqlInjectionProtection

    NAVIGATION_FILTERS = %i[summary_rows facet split_by chart_mode order locality_slug].freeze
    SEARCH_QUERY_KEYS = (%i[s scope from to f g sort results] + NAVIGATION_FILTERS).map(&:to_s).freeze
    RECORD_FRAGMENTS = %w[navigation localities].freeze

    self.cms_application_pages = false

    prepend_before_action :redirect_census_landing, only: %i[index search]
    prepend_before_action :validate_record_identifier, only: %i[show edit update destroy save_as reviewed make_person previous next]
    prepend_before_action :check_access, except: :rebuild
    prepend_before_action :no_store, if: :record_fragment
    prepend_around_action :load_settings
    before_action :load_census_records, only: :columns
    before_action :restore_search, only: %i[index search], if: -> { request.format.html? }

    respond_to :json, only: %i[index search show]
    respond_to :csv, only: %i[index search]
    respond_to :html

    def rebuild
      authorize! :manage, :all
      CensusYears.each do |year|
        CensusRecord.for_year(year).rebuild_pg_search_documents
      end
      flash[:notice] = 'Person index rebuilt.'
      redirect_back_or_to(root_path)
    end

    # Serves the landing page, JSON index, and verified CSV downloads.
    def index
      @page_title = page_title
      authorize! :read, resource_class
      respond_to do |format|
        format.html do
          load_census_grid
          render action: :index
        end
        format.csv do
          render_csv("census-records-#{year}", resource_class, path: census_search_path(**census_route_options, format: :csv)) do
            @search = build_census_search
          end
        end
        format.json do
          load_census_grid
          render_json
        end
        format.any { head :not_acceptable }
      end
    end

    # Serves filtered searches under a route distinct from public record URLs.
    def search
      index
    end

    def advanced_search_filters; end

    # Serves the historical document, JSON, or a private fragment for the same readable record.
    def show
      if @detail_cache&.ready? && (html = @detail_cache.read)
        authorize_cached_detail!
        request.session_options[:skip] = true
        report_detail_cache('HIT')
        return render html: html.html_safe, layout: false
      end

      report_detail_cache('ERROR') if @detail_cache && !@detail_cache.ready?
      @model = resource_class.find(params[:id])
      authorize! :read, @model
      if legacy_census_url? && html_record_request?
        return redirect_census_url(census_record_path(**census_route_options, id: @model.id))
      end

      respond_to do |format|
        format.html do
          if record_fragment
            render_record_fragment
          else
            @record = @model.decorate
            @public_census_document = public_census_document?
            # Even an existing session can expire normally while viewing public documents.
            request.session_options[:skip] = true if @public_census_document
            load_household_and_matches
            prepare_private_detail_navigation unless @public_census_document
            render_detail_cache_miss if @detail_cache&.ready?
          end
        end
        format.json { render json: CensusRecordSerializer.new(@model.decorate).serializable_hash }
        format.any { head :not_acceptable }
      end
    end

    def new
      authorize! :create, resource_class
      return redirect_census_url(new_census_record_path(**census_route_options)) if legacy_census_url?

      @record = resource_class.new
      @record.set_defaults
      @record.attributes = prefill_params if params[:attributes]
      @record.locality = Locality.first if Locality.count == 1
    end

    # Used to populate the building_id field on census forms
    def building_autocomplete
      record = resource_class.new street_house_number: params[:house],
                                  street_prefix: params[:prefix],
                                  street_name: params[:street],
                                  street_suffix: params[:suffix],
                                  locality_id: params[:locality_id]
      record.auto_strip_attributes
      buildings = Buildings::PossibleMatches.perform(record)
      render json: buildings.to_json
    end

    # Any text field that has autocomplete=off is hooked up to autocomplete based on controlled vocabulary and other
    # entries for that field for that year.
    def autocomplete
      results = AttributeAutocomplete.new(
        attribute: params[:attribute],
        term: params[:term],
        year:, resource_class:,
      ).perform
      render json: results
    end

    def edit
      @navigation_context = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @record = resource_class.find params[:id]
      authorize! :update, @record
      redirect_census_url(edit_census_record_path(**census_route_options, id: @record.id)) if legacy_census_url?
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
        redirect_back_to_census
      end
    end

    def save_as
      @record = resource_class.find params[:id]
      authorize! :create, resource_class
      after_saved
    end

    def reviewed
      @record = resource_class.find params[:id]
      authorize! :review, @record
      @record.review! current_user
      flash[:notice] = 'The census record is marked as reviewed and available for public view.'
      redirect_back_to_census(legacy_path: navigation_detail_path(@record.id))
    end

    def bulk_review
      authorize! :review, resource_class
      params[:from] = 0
      params[:to] = 100
      load_census_records

      @search.scoped.to_a.each do |record|
        next if record.reviewed?

        record.review! current_user
      end

      flash[:notice] = 'The census records are marked as reviewed and available for public view.'
      redirect_back_to_census(legacy_path: grid_results_path(**grid_results_query.slice(*SEARCH_QUERY_KEYS).symbolize_keys))
    end

    def bulk_person_match
      authorize! :review, resource_class
      params[:from] = 0
      params[:to] = 100
      load_census_records

      count = 0
      @search.scoped.to_a.each do |record|
        next if record.person_id.present?

        person = People::GenerateFromCensusRecord.call(record:)
        count += 1 if person.persisted?
      end

      flash[:notice] = "Person records have been generated for #{count} census records."
      redirect_back_to_census(legacy_path: grid_results_path(**grid_results_query.slice(*SEARCH_QUERY_KEYS).symbolize_keys))
    end

    def make_person
      @record = resource_class.find params[:id]
      authorize! :create, resource_class
      person = People::GenerateFromCensusRecord.call(record: @record)
      if person.persisted?
        flash[:notice] = 'A new person record has been created from this census record.'
      else
        error_message = 'Unable to create a person record from this census record. '
        error_message += person.errors.full_messages.to_sentence if person.errors.any?
        flash[:error] = error_message
      end
      redirect_back_to_census(legacy_path: navigation_detail_path(@record.id))
    end

    helper_method :bulk_update_search_token

    private

    # Match the show responder's HTML-first negotiation, including Accept: */*.
    # @return [Boolean] Whether this detail request will receive HTML.
    def html_record_request?
      action_name == 'show' && request.negotiate_mime([Mime[:html], Mime[:json]]) == Mime[:html]
    end

    # These requests share the detail path so the existing Nginx detail limit covers them.
    # @return [String, nil] The requested fragment for an HTML detail request.
    def record_fragment
      return unless html_record_request?

      fragment = request.query_parameters['record_fragment']
      fragment if RECORD_FRAGMENTS.include?(fragment)
    end

    # Identifies the full anonymous document. Forge and explicit locality URLs keep their behavior.
    # @return [Boolean]
    def public_census_document?
      html_record_request? && !record_fragment &&
        !user_signed_in? && params[:forge_view] != '1' && !params.key?(:locality_slug) &&
        !flash.key?(:census_navigation_notice)
    end

    # The normal route and navigation-only links share a public document.
    # @return [Boolean] Whether request state is safe to omit from the cache key.
    def cacheable_detail_request?
      public_census_document? && request.get? && !request.headers['Turbo-Frame'] &&
        params[:format].nil? && params[:id].to_s.match?(/\A[1-9][0-9]*\z/) &&
        request.path_info == census_record_path(**census_route_options, id: params[:id]) &&
        (request.query_parameters.keys - ['navigation']).empty?
    end

    # Sets up the anonymous detail cache before loading the record. A suspended
    # cache or unreadable generation snapshot falls back to dynamic rendering.
    def prepare_detail_cache
      return unless action_name == 'show' && DetailPageCache.enabled?

      unless cacheable_detail_request?
        report_detail_cache('BYPASS')
        return
      end

      no_store
      context = [request.base_url, request.script_name, I18n.locale]
      cache = DetailPageCache.new(year:, jurisdiction: census_definition.jurisdiction, id: params[:id], context:)
      suspended = DetailPageCache.refresh_public_settings
      if cache.ready? && !suspended
        @detail_cache = cache
      else
        report_detail_cache(suspended ? 'BYPASS' : 'ERROR')
      end
    end

    # The primary key probe enforces record availability and review without
    # instantiating a Census row or allowing access after its review is withdrawn.
    def authorize_cached_detail!
      access = resource_class.uncached { resource_class.where(id: params[:id]).pick(:id, :reviewed_at) }
      raise ActiveRecord::RecordNotFound unless access
      raise CanCan::AccessDenied unless access.last
    end

    def render_detail_cache_miss
      html = render_to_string(action: :show, layout: 'application')
      status = response.status == 200 && @detail_cache.write(html) ? 'MISS' : 'ERROR'
      report_detail_cache(status)
      render html: html.html_safe, layout: false
    end

    def report_detail_cache(status)
      response.set_header('X-HistoryForge-Census-Cache', status)
      Rails.logger.info("Census detail cache status=#{status} year=#{year}")
    end

    def use_locality_context?
      !public_census_document?
    end

    def render_record_fragment
      case record_fragment
      when 'navigation'
        @search_navigation_context = search_navigation_context
        render partial: 'navigation_frame'
      when 'localities'
        @record_return_path = census_record_path(**census_route_options, id: @model.id, navigation: explicit_grid_navigation(*NAVIGATION_FILTERS))
        render partial: 'localities_frame'
      end
    end

    # Publishes only a year-specific hint. The criteria stay in the Rails session.
    def restore_search
      super
      return if user_signed_in?

      if saved_grid_navigation
        cookies[navigation_hint_cookie] = { value: '1', expires: 2.weeks.from_now, same_site: :lax }
      elsif cookies[navigation_hint_cookie]
        cookies.delete(navigation_hint_cookie)
      end
    end

    # @return [String] A browser-readable cookie name shared by the search and its record pages.
    def navigation_hint_cookie
      "hf_census_navigation_#{year}"
    end
    helper_method :navigation_hint_cookie

    # An old form can send its obsolete page as the referrer. After handling the
    # write, return directly to the corresponding current page.
    def redirect_back_to_census(legacy_path: nil)
      index_path = census_records_path(**census_route_options)
      return redirect_to(legacy_path || index_path) if legacy_census_url?

      redirect_back fallback_location: index_path
    end

    # Redirect old HTML links and CSV challenges directly to their canonical action.
    # JSON clients and submitted forms continue to reach the original action directly.
    def redirect_census_landing
      return unless (request.get? || request.head?) && (request.format.html? || request.format.csv?)

      query = request.query_parameters
      filtered = action_name == 'index' && !query['reset'] && (query.keys & SEARCH_QUERY_KEYS).any?
      return unless legacy_census_url? || filtered

      filters = query['s']
      SearchQueryBuilder.parse_filters(filters) if query.key?('s') && !filters.is_a?(Hash)
      authorize! :read, resource_class
      format = request.path_parameters[:format]
      if filtered || action_name == 'search' || request.format.csv?
        response.headers['X-Robots-Tag'] = VerifyCsvDownload::ROBOTS_TAG if request.format.csv?
        redirect_census_url(census_search_path(**census_route_options, format:))
      else
        redirect_census_url(census_records_path(**census_route_options, format:))
      end
    end

    # Only display routes accept a descriptive suffix. Keep every action's
    # database lookup independent of ActiveRecord's numeric-prefix coercion.
    def validate_record_identifier
      parameter = request.path_parameters[:id]
      id = if action_name == 'show'
             DescriptiveRecordUrl.record_id(parameter)
           elsif parameter.to_s.match?(/\A[1-9][0-9]*\z/)
             parameter.to_i
           end
      raise ActiveRecord::RecordNotFound, 'Invalid census record ID' unless id

      params[:id] = id.to_s
    end

    def grid_results_path(**query)
      census_search_path(**query, **census_route_options)
    end

    def restored_search_location(options)
      query = options.except(:action)
      if query.except(:forge_view).empty?
        census_records_path(**query, **census_route_options)
      else
        census_search_path(**query, **census_route_options)
      end
    end

    def load_household_and_matches
      readable = method(:census_record_readable?)
      @readable_fellows = @model.fellows.select(&readable)
      return unless @model.person_id.nil? && can?(:review, @model)

      @person_match_suggestions = People::LikelyMatches.call(record: @model, readable:)
      other_appearances = @person_match_suggestions.flat_map(&:existing_appearances)
      ActiveRecord::Associations::Preloader.new(records: other_appearances, associations: :locality).call
    end

    # Loads criteria for detail and edit links and consumes a private navigation notice.
    def prepare_private_detail_navigation
      @navigation_context = explicit_grid_navigation(*NAVIGATION_FILTERS)
      @search_navigation_context = search_navigation_context unless params[:forge_view] == '1'
      return unless (notice = flash[:census_navigation_notice])

      no_store
      flash.delete(:census_navigation_notice)
      flash.now[:notice] = notice
    end

    def navigation_search(navigation)
      CensusRecordSearch.generate(
        params: navigation, definition: census_definition, user: current_user, creator_scope: creator_search_scope(resource_class)
      )
    end

    def navigation_detail_path(id, navigation: nil)
      census_record_path(**census_route_options, id:, navigation:)
    end

    # A navigation notice makes the following Census detail response private.
    def set_navigation_notice(message)
      flash[:census_navigation_notice] = message
    end

    def search_key
      census_definition.year_in_words || census_definition.id
    end

    memoize :search_key

    # This is a blanket access check for whether this census year is activated for this HF instance
    def check_access
      census_definition
      prepare_detail_cache
      permission_denied unless can_census?(year)
    end

    def resource_class
      census_definition.model
    end

    memoize :resource_class
    helper_method :resource_class

    NULLABLES = %w[on nil].freeze

    def resource_params
      fields = census_form_fields
      fields << :person_id if @record
      attributes = permitted_census_params(:census_record, fields)
      attributes.delete(:person_id) if attributes.key?(:person_id) && !can_link_person?(attributes[:person_id])
      attributes.transform_values do |value|
        NULLABLES.include?(value) ? nil : value
      end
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

    def can_link_person?(person_id)
      return true if can?(:review, @record)
      return false unless params[:context] == 'person' && @record.person_id.nil?

      person = Person.find_by(id: person_id)
      person && can?(:update, person)
    end

    def after_saved
      if params[:context] == 'person' && @record.person
        redirect_to @record.person
      elsif params[:then].present?
        attributes = NextCensusRecordAttributes.call(@record, params[:then])
        redirect_to new_census_record_path(**census_route_options, attributes:)
      else
        redirect_to polymorphic_path(@record, navigation: @navigation_context)
      end
    end

    def search_params
      grid_search_params(:facet, :split_by, :chart_mode, :order, :locality_slug, summary_rows: {})
    end

    def bulk_update_search_token
      filters = @search.s if @search.active?
      locality_id = Current.locality_id unless filters&.key?('locality_id_in')
      return if filters.blank? && @search.scope.blank? && @search.summary_rows.empty? && locality_id.nil?

      criteria = { 's' => filters, 'scope' => @search.scope&.to_s,
                   'summary_rows' => @search.summary_rows, 'locality_id' => locality_id }
      BulkUpdate.search_verifier.generate([current_user.id, year, criteria])
    end

    def load_census_records
      authorize! :read, resource_class
      @search = build_census_search
    end

    # Builds a search for a request that has already been authorized to read the census year.
    # @return [CensusRecordSearch]
    def build_census_search
      CensusRecordSearch.generate(
        params: search_params, definition: census_definition, user: current_user, creator_scope: creator_search_scope(resource_class)
      )
    end

    def load_census_grid
      @search = build_census_search
      @translator = CensusGridTranslator.new(@search)
    end

    def render_json
      if params[:query_values].is_a?(String)
        render json: @search.query_values(params[:query_values], params[:term].to_s.strip)
      elsif params[:refine] == '1'
        render json: @search.refinement_counts
      elsif params[:from]
        navigation = grid_navigation_context(*NAVIGATION_FILTERS)
        render json: @translator.row_data { |id| census_record_path(**census_route_options, id:, navigation:) }
      else
        render json: @search.results.map { |record| CensusRecordSerializer.new(record).serializable_hash }.to_a
      end
    end

    def census_record_search_class
      "CensusRecord#{year}Search".safe_constantize
    end

    memoize :census_record_search_class

    def page_title
      "#{year} US Census Records"
    end
  end
end
