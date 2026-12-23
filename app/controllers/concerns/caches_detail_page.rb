# frozen_string_literal: true

# Handles full HTML delivery for an anonymous detail action. The including
# controller supplies request eligibility, cache identity, access, and reporting.
module CachesDetailPage
  private

  # Serves an HTML detail document using the controller's cache and access rules.
  # @yieldreturn [Object] The authorized page view model, built only for live renders.
  def serve_detail_page
    respond_to do |format|
      format.html do
        public_document = standard_detail_document? && cacheable_detail_request?
        prepare_detail_cache(cacheable: public_document)
        unless render_cached_detail
          page = yield
          render_detail_page(public_document:) { page }
        end
      end
      format.any { head :not_acceptable }
    end
  end

  # Call inside the HTML responder before loading records or checking publication
  # settings. Capture generations before refreshing the settings used for the cache version.
  # @param cacheable [Boolean] Whether the request can use shared HTML.
  def prepare_detail_cache(cacheable: cacheable_detail_request?)
    no_store if user_signed_in?
    return unless detail_page_caching_enabled?

    return report_detail_cache('BYPASS') unless cacheable

    no_store
    entry = capture_detail_cache(read_only: request.head?)
    return report_detail_cache('BYPASS') unless entry
    return report_detail_cache('BYPASS') if refresh_detail_cache_settings
    return report_detail_cache(request.head? ? 'BYPASS' : 'ERROR') unless entry.ready?

    @detail_cache = entry
  end

  # Keeps non-HTML responses out of the cache and publishes their bypass status.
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
  # @param public_document [Boolean, nil] Whether the layout uses public fragments.
  # @yieldparam public_document [Boolean, nil] Whether the page can omit private navigation.
  # @yieldreturn [Object] The page view model supplied to the show template.
  def render_detail_page(public_document: @detail_cache&.ready?)
    @public_detail_document = public_document
    request.session_options[:skip] = true if public_document
    locals = { page: yield(public_document) }
    return render(:show, locals:) unless @detail_cache&.ready?

    html = render_to_string(action: :show, layout: 'application', locals:)
    status = response.status == 200 && @detail_cache.write(html) ? 'MISS' : 'ERROR'
    report_detail_cache(status)
    render html: html.html_safe, layout: false
  end

  # @return [Boolean] Whether this HTML request can use a shared document.
  def cacheable_detail_request?
    !user_signed_in? && flash.empty? && (request.get? || request.head?)
  end

  # An explicit locality link changes the session, which a cache hit skips writing.
  # @return [Boolean] Whether this is the standard detail response.
  def standard_detail_document?
    !params[:locality_slug]
  end

  # @return [Array] Request values that can change absolute and localized links.
  def detail_cache_context
    [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL']]
  end

  def detail_page_caching_enabled?
    DetailPages::Cache.enabled?
  end
end
