# frozen_string_literal: true

module VerifyCsvDownload
  extend ActiveSupport::Concern

  ACTION = 'csv_download'
  ERROR_MESSAGE = 'Your download could not start.'
  ROBOTS_TAG = 'noindex, nofollow'
  STATUS_COOKIE_PREFIX = 'csv_download_'
  STATUS_COOKIE_PATTERN = /\A#{STATUS_COOKIE_PREFIX}[0-9a-f]{32}\z/

  included do
    after_action :signal_csv_download_ready, if: -> { @verified_csv_status_cookie.present? }
  end

  private

  # Renders a challenge for a download link and allows generation only after a
  # successful POST. Callers authenticate and authorize the user before invoking
  # this check. The response token comes from the form body.
  # @param path [String] The local route that accepts the download POST.
  # @param retry_path [String] The local GET route that starts a new download.
  # @return [Boolean] Whether the caller can generate the CSV.
  def verify_csv_download(path:, retry_path: path)
    response.headers['Cache-Control'] = 'no-store'
    response.headers['X-Robots-Tag'] = ROBOTS_TAG
    @csv_site_key = AppConfig[:recaptcha_site_key]
    secret_key = AppConfig[:recaptcha_secret_key]
    if @csv_site_key.blank? || secret_key.blank?
      render_csv_challenge('CSV downloads are temporarily unavailable.', status: :service_unavailable)
      return false
    end

    query = request.query_parameters.except('csv_recaptcha_token', 'csv_download_status_cookie').to_query
    @csv_download_path = [path, query.presence].compact.join('?')
    @csv_retry_path = [retry_path, query.presence].compact.join('?')
    token = request.request_parameters['csv_recaptcha_token']
    if request.post?
      if token.is_a?(String) && token.present? &&
        verify_recaptcha(response: token, action: ACTION, minimum_score: 0.5, secret_key:)
        status_cookie = request.request_parameters['csv_download_status_cookie']
        @verified_csv_status_cookie = status_cookie if status_cookie.is_a?(String) && status_cookie.match?(STATUS_COOKIE_PATTERN)
        return true
      end

      render_csv_challenge(ERROR_MESSAGE, status: :unprocessable_content)
    else
      render_csv_challenge
    end
    false
  rescue Recaptcha::RecaptchaError
    render_csv_challenge(ERROR_MESSAGE, status: :service_unavailable)
    false
  end

  def render_csv_challenge(message = nil, status: :ok)
    @page_title = 'Download CSV'
    @csv_verification_message = message
    @csv_download_status_cookie = "#{STATUS_COOKIE_PREFIX}#{SecureRandom.hex(16)}"
    render 'shared/csv_download', formats: [:html], content_type: 'text/html', status:
  end

  # Signals acceptance to the page that submitted the form. The browser keeps
  # that page open when the response is a file attachment.
  def signal_csv_download_ready
    return unless response.successful? && response.headers['Content-Disposition'].to_s.start_with?('attachment;')

    cookies[@verified_csv_status_cookie] = { value: 'ready', expires: 1.minute.from_now, secure: request.ssl?, same_site: :strict }
  end
end
