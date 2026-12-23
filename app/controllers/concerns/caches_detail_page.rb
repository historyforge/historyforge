# frozen_string_literal: true

# Negotiates and delivers full detail documents. The resource cache owns key
# identity and invalidation. The controller builds the authorized live page.
module CachesDetailPage
  private

  # Serves an HTML detail document using the resource's cache and access rules.
  # @param cache [Class] The resource's record cache.
  # @param cache_header [String] The response header for cache delivery status.
  # @param variant [Array] Request values that select different public content.
  # @yieldreturn [Object] The authorized page view model, built only for live renders.
  def serve_detail_page(cache:, cache_header:, variant: [])
    respond_to do |format|
      format.html do
        @detail_cache_family = cache
        @detail_cache_header = cache_header
        @detail_cache_variant = variant
        public_document = public_detail_document?
        prepare_detail_cache(cacheable: public_document)
        unless render_cached_detail
          page = yield
          render_detail_page(public_document:, shared_navigation: public_document) { page }
        end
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
    cache_suspended = refresh_detail_cache_settings
    return report_detail_cache('BYPASS') if cache_suspended
    return report_detail_cache(request.head? ? 'BYPASS' : 'ERROR') unless entry.ready?

    @detail_cache = entry
  end

  # Publishes the legacy Census bypass status until that action moves to serve_detail_page.
  def render_uncached_detail
    no_store if user_signed_in?
    report_detail_cache('BYPASS') if detail_page_caching_enabled?
    yield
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
  # @param public_document [Boolean] Whether the layout uses public fragments.
  # @param shared_navigation [Boolean] Whether the browser adds search criteria to bare links.
  #   Census defaults to using bare links only when rendering HTML for storage.
  # @yieldparam public_document [Boolean] Whether the layout uses public fragments.
  # @yieldreturn [Object] The page view model supplied to the show template.
  def render_detail_page(public_document:, shared_navigation: @detail_cache&.ready?)
    @public_detail_document = public_document
    @shared_detail_navigation = shared_navigation
    request.session_options[:skip] = true if public_document
    locals = { page: yield(public_document) }
    return render(:show, locals:) unless @detail_cache&.ready?

    html = render_to_string(action: :show, layout: 'application', locals:)
    status = response.status == 200 && @detail_cache.write(html) ? 'MISS' : 'ERROR'
    report_detail_cache(status)
    render html: html.html_safe, layout: false
  end

  def capture_detail_cache(read_only:)
    context = [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL'], *@detail_cache_variant]
    @detail_cache_family.capture(id: request.path_parameters[:id], context:, read_only:)
  end

  # @return [Boolean] Whether delivery is suspended after refreshing visibility settings.
  def refresh_detail_cache_settings
    @detail_cache_family.refresh_public_settings
  end

  # Rechecks the same read permission as the live action against the current row.
  def authorize_cached_detail!
    authorize! :read, resource_class.uncached { resource_class.find(params[:id]) }
  end

  def report_detail_cache(status)
    response.set_header(@detail_cache_header, status)
    Rails.logger.info("#{@detail_cache_family::LOG_LABEL} status=#{status}")
  end

  # Explicit locality links write the session. Flash and editor controls are visitor-specific.
  # @return [Boolean] Whether to render the ordinary public document.
  def public_detail_document?
    !params[:locality_slug] && !user_signed_in? && flash.empty? && (request.get? || request.head?)
  end

  def detail_page_caching_enabled?
    DetailPages::Cache.enabled?
  end
end
