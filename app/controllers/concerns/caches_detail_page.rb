# frozen_string_literal: true

# Negotiates and delivers full detail documents. The resource cache owns key
# identity and invalidation. The controller builds the authorized live page.
module CachesDetailPage
  CACHE_STATUS_HEADER = 'X-HistoryForge-Detail-Cache'

  private

  # Serves an HTML detail document using the resource's cache and access rules.
  # @param cache [Class] The resource's record cache.
  # @param check_access [#call, nil] A schedule-level check after settings refresh.
  #   If it sends a response, delivery ends before reading HTML or building a page.
  # @yieldparam public_document [Boolean] Whether the page is the shared public document.
  # @yieldreturn [Object] The authorized page view model, built only for live renders.
  def serve_detail_page(cache:, check_access: nil)
    respond_to do |format|
      format.html do
        @detail_cache_family = cache
        public_document = public_detail_document?
        prepare_detail_cache(cacheable: public_document)
        check_access&.call
        next if performed? || render_cached_detail

        render_detail_page(yield(public_document), public_document:)
      end
      format.any { head :not_acceptable }
    end
  end

  # Call inside the HTML responder before loading records or checking publication
  # settings. Capture generations before refreshing the settings used for the cache version.
  # @param cacheable [Boolean] Whether the request can use shared HTML.
  def prepare_detail_cache(cacheable:)
    no_store if user_signed_in?
    return unless detail_page_caching_enabled?

    return report_detail_cache('BYPASS') unless cacheable

    no_store
    entry = capture_detail_cache(read_only: request.head?)
    return report_detail_cache('BYPASS') unless entry
    DetailPages::PublicSettings.refresh
    return report_detail_cache(request.head? ? 'BYPASS' : 'ERROR') unless entry.ready?

    @detail_cache = entry
  end

  # Call before loading the show action's record and evidence.
  # @return [Boolean] Whether an authorized hit rendered the response.
  def render_cached_detail
    return false unless @detail_cache&.ready?

    if (html = @detail_cache.read)
      authorize_cached_detail!
      request.session_options[:skip] = true
      report_detail_cache('HIT')
      render html: html.html_safe, layout: false
      return true
    end

    if !@detail_cache.ready?
      report_detail_cache('ERROR')
    elsif request.head?
      report_detail_cache('BYPASS')
    end

    @detail_cache = nil if request.head?
    false
  end

  # Renders the authorized full HTML document after a cache miss or bypass.
  # @param page [Object] View model supplied to the show template.
  # @param public_document [Boolean] Whether the layout uses public fragments.
  def render_detail_page(page, public_document:)
    @public_detail_document = public_document
    request.session_options[:skip] = true if public_document
    locals = { page: }
    return render(:show, locals:) unless @detail_cache&.ready?

    html = render_to_string(action: :show, layout: 'application', locals:)
    status = response.status == 200 && @detail_cache.write(html) ? 'MISS' : 'ERROR'
    report_detail_cache(status)
    render html: html.html_safe, layout: false
  end

  def capture_detail_cache(read_only:)
    context = [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL']]
    @detail_cache_family.capture(id: request.path_parameters[:id], context:, read_only:)
  end

  # Rechecks the same read permission as the live action against the current row.
  def authorize_cached_detail!
    authorize! :read, resource_class.uncached { resource_class.find(params[:id]) }
  end

  def report_detail_cache(status)
    response.set_header(CACHE_STATUS_HEADER, status)
    Rails.logger.info("#{@detail_cache_family::LOG_LABEL} status=#{status}")
  end

  # Explicit locality links write the session. Flash and editor controls are visitor-specific.
  # @param show_guest_flash [Boolean] Whether a pending guest alert requires a personalized page.
  # @return [Boolean] Whether to render the ordinary public document.
  def public_detail_document?(show_guest_flash: true)
    !params[:locality_slug] && !user_signed_in? && (request.get? || request.head?) &&
      (!show_guest_flash || flash.empty?)
  end

  def detail_page_caching_enabled?
    DetailPages::Cache.enabled?
  end
end
