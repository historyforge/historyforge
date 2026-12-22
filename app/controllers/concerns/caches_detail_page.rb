# frozen_string_literal: true

# Handles full HTML delivery for an anonymous detail action. The including
# controller supplies request eligibility, cache identity, access, and reporting.
module CachesDetailPage
  private

  # Call before loading records or checking publication settings. The suspension
  # check also refreshes settings for controllers that authorize from a snapshot.
  # @param full_document [Boolean] Whether the action is serving its standard detail page.
  def prepare_detail_cache(full_document: true)
    return unless detail_page_caching_enabled?

    return report_detail_cache('BYPASS') unless full_document && cacheable_detail_request?

    no_store
    entry = capture_detail_cache(read_only: request.head?)
    return report_detail_cache('BYPASS') unless entry
    return report_detail_cache('BYPASS') if detail_cache_suspended?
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

  # @param formats [Array<Symbol>] Formats offered by the action, in negotiation order.
  def cacheable_html_detail_request?(*formats)
    return false if user_signed_in? || !flash.empty?

    (request.get? || request.head?) && negotiates_html?(*formats)
  end

  # A hit returns before respond_to. Match the same HTTP negotiation so cached
  # HTML cannot replace a representation such as JSON.
  # @param formats [Array<Symbol>] Formats offered by the action, in negotiation order.
  # @return [Boolean] Whether Rails will select the HTML document.
  def negotiates_html?(*formats)
    request.negotiate_mime(formats.map { |format| Mime[format] }) == Mime[:html]
  end

  # @return [String, nil] A live fragment served separately from the full page.
  def detail_record_fragment
    fragment = request.query_parameters['record_fragment']
    fragment if %w[localities navigation].include?(fragment)
  end

  # Forge embeds and explicit locality links use their own response or update
  # the session. A cache hit skips writing to the session.
  # @param fragment [String, nil] A recognized live fragment for this record.
  # @return [Boolean] Whether this is the standard detail response.
  def standard_detail_document?(fragment)
    !fragment && params[:forge_view] != '1' && !params[:locality_slug]
  end

  # @return [Array] Request values that can change absolute and localized links.
  def detail_cache_context
    [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL']]
  end

  def detail_page_caching_enabled?
    return false unless ENV['HF_ACTION_CACHE'] == '1'

    !Rails.env.development? || Rails.application.config.action_controller.perform_caching
  end
end
