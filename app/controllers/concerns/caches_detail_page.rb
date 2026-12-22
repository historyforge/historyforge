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
    entry = capture_detail_cache
    return report_detail_cache('BYPASS') unless entry
    return report_detail_cache('BYPASS') if detail_cache_suspended?
    return report_detail_cache('ERROR') unless entry.ready?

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

    report_detail_cache('ERROR') unless @detail_cache.ready?
    false
  end

  # Call after the normal show action has authorized and prepared its template.
  # A bypass or unavailable cache leaves Rails to render the action normally.
  # @param locals [Hash] The show template's local variables.
  # @return [Boolean] Whether this method rendered the response.
  def render_detail_cache_miss(locals: {})
    return false unless @detail_cache&.ready?

    html = render_to_string(action: :show, layout: 'application', locals:)
    status = response.status == 200 && @detail_cache.write(html) ? 'MISS' : 'ERROR'
    report_detail_cache(status)
    render html: html.html_safe, layout: false
    true
  end

  # A cache hit returns before respond_to, so use the same negotiation it uses.
  # request.format.html? checks the first requested type and also accepts MIME
  # types such as Turbo Stream. The cache serves only the negotiated HTML document.
  # @param formats [Array<Mime::Type>] Formats offered by the action, in negotiation order.
  # @return [Boolean] Whether this request can share a complete anonymous HTML document.
  def cacheable_html_detail_request?(formats:)
    return false if user_signed_in? || !flash.empty?
    # HEAD uses the normal renderer without filling the shared HTML cache.
    return false unless request.request_method == 'GET'

    request.negotiate_mime(formats) == Mime[:html]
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
