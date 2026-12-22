# frozen_string_literal: true

# Handles full HTML delivery for an anonymous detail action. The including
# controller supplies request eligibility, cache identity, access, and reporting.
module CachesDetailPage
  private

  # Call before loading records or checking publication settings. The suspension
  # check also refreshes settings for controllers that authorize from a snapshot.
  def prepare_detail_cache
    return unless detail_page_caching_enabled?

    return report_detail_cache('BYPASS') unless cacheable_detail_request?

    no_store
    entry = capture_detail_cache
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

  # @param path [String] The canonical detail route without a format suffix.
  # @param formats [Array<Mime::Type>] Formats offered by the action, in negotiation order.
  # @return [Boolean] Whether this request can share a complete anonymous HTML document.
  def canonical_public_detail_request?(path:, formats:)
    return false if user_signed_in? || Current.locality_id || !flash.empty?
    return false unless request.get? && !request.headers['Turbo-Frame']
    return false unless request.query_parameters.empty? && request.request_parameters.empty?
    return false unless params[:id].to_s.match?(/\A[1-9][0-9]*\z/) && request.path_info == path

    request.negotiate_mime(formats) == Mime[:html] && !search_navigation_context
  end

  # @return [Array] Request values that can change absolute and localized links.
  def detail_cache_context
    [request.base_url, request.script_name, I18n.locale, ENV['BASE_URL']]
  end

  def detail_locality_fragment?
    request.query_parameters['record_fragment'] == 'localities'
  end

  # Render the interactive locality menu after the caller authorizes the record.
  # @param return_path [String] The canonical path for the locality form's redirect.
  def render_detail_locality_fragment(return_path)
    @record_return_path = return_path
    render partial: 'layouts/detail_localities_frame'
  end

  def detail_page_caching_enabled?
    return false unless ENV['HF_ACTION_CACHE'] == '1'

    !Rails.env.development? || Rails.application.config.action_controller.perform_caching
  end
end
