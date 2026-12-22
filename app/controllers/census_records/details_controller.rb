# frozen_string_literal: true

module CensusRecords
  # Serves full documents, live fragments, and JSON for one census record.
  class DetailsController < ApplicationController
    include CachesDetailPage
    include RecordNavigationContext
    include CensusRoute

    NAVIGATION_FILTERS = CensusRoute::NAVIGATION_FILTERS

    prepend_before_action :check_access
    prepend_before_action :no_store, if: :record_fragment
    prepend_around_action :load_settings

    respond_to :json, :html

    # Serves the historical document, JSON, or a private fragment for the same readable record.
    def show
      no_store if user_signed_in?
      response.set_header('X-Robots-Tag', 'noindex, nofollow') if ENV['DISALLOW_INDEXING'] == 'true'
      return if render_cached_detail

      @model = resource_class.find(params[:id])
      authorize! :read, @model

      respond_to do |format|
        format.html do
          if record_fragment
            render_record_fragment
          else
            render_detail_document
          end
        end
        format.json { render json: CensusRecordSerializer.new(@model).serializable_hash }
        format.any { head :not_acceptable }
      end
    end

    private

    # Refreshes public settings through cache preparation before checking year visibility.
    def check_access
      census_definition
      prepare_detail_cache
      permission_denied unless can_census?(year)
    end

    def render_detail_document
      render_detail_page(public_document: public_census_document?) do |public_document|
        navigation = prepare_private_detail_navigation unless public_document
        document = BuildDetailPage.call(
          record: @model, ability: current_ability, readable: method(:census_record_readable?),
          people_visible: can_people?, public_document:, navigation:,
          url_options: url_options.except(:_recall)
        )
        response.set_header('X-Robots-Tag', 'noindex, nofollow') unless document.indexable
        # The shared Forge layout uses the current record for its exit link.
        @record = document.page.record
        document.page
      end
    end

    # Match the show responder's HTML-first negotiation, including Accept: */*.
    # @return [Boolean] Whether this detail request will receive HTML.
    def html_record_request?
      negotiates_html?(:html, :json)
    end

    # These requests share the detail path so the existing Nginx detail limit covers them.
    # @return [String, nil] The requested fragment for an HTML detail request.
    def record_fragment
      detail_record_fragment if html_record_request?
    end

    # Identifies the full anonymous document. Forge and explicit locality URLs keep their behavior.
    # @return [Boolean]
    def public_census_document?
      html_record_request? && !record_fragment &&
        !user_signed_in? && params[:forge_view] != '1' && !params.key?(:locality_slug)
    end

    # Census routes validate the record ID. Public HTML aliases share its cache entry.
    def cacheable_detail_request?
      public_census_document? && (request.get? || request.head?)
    end

    # @return [DetailPages::Cache::Entry] Snapshot for the canonical Census detail URL.
    def capture_detail_cache(read_only:)
      publication = ENV.values_at('BASE_URL', 'APP_NAME', 'CENSUS_DATA_LICENSE_URL')
      context = [request.base_url, request.script_name, I18n.locale, *publication]
      DetailPageCache.capture(year:, jurisdiction: census_definition.jurisdiction, id: params[:id], context:, read_only:)
    end

    # @return [Boolean] Whether a durable invalidation failure suspends Census cache delivery.
    def detail_cache_suspended?
      DetailPageCache.refresh_public_settings
    end

    # The primary key probe enforces record availability and review without
    # instantiating a Census row or allowing access after its review is withdrawn.
    def authorize_cached_detail!
      access = resource_class.uncached { resource_class.where(id: params[:id]).pick(:id, :reviewed_at) }
      raise ActiveRecord::RecordNotFound unless access
      raise CanCan::AccessDenied unless access.last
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
        render partial: 'navigation_frame', locals: { record_id: @model.id, search: search_navigation_context }
      when 'localities'
        @record_return_path = census_record_path(**census_route_options, id: @model.id, navigation: explicit_grid_navigation(*NAVIGATION_FILTERS))
        render partial: 'layouts/detail_localities_frame'
      end
    end

    # Loads criteria carried from the census grid.
    # @return [ShowViewModel::Navigation] Request navigation for the full document.
    def prepare_private_detail_navigation
      criteria = explicit_grid_navigation(*NAVIGATION_FILTERS)
      search = search_navigation_context unless params[:forge_view] == '1'
      ShowViewModel::Navigation.new(criteria:, search:)
    end
  end
end
