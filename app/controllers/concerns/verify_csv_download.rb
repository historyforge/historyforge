# frozen_string_literal: true

# Checks the visitor before preparing or sending a CSV attachment.
module VerifyCsvDownload
  extend ActiveSupport::Concern

  include HumanCheck

  ROBOTS_TAG = 'noindex, nofollow'
  STATUS_COOKIE_PREFIX = 'csv_download_'
  STATUS_COOKIE_PATTERN = /\A#{STATUS_COOKIE_PREFIX}[0-9a-f]{32}\z/

  included do
    after_action :signal_csv_download_ready, if: -> { @verified_csv_status_cookie.present? }
  end

  private

  # @param path [String] The local route that accepts the download POST.
  # @param retry_path [String] The canonical GET route used after the human check or on retry.
  # @return [Boolean] Whether the cleared visitor submitted a POST and the caller can generate the CSV.
  def verify_csv_download(path:, retry_path: path)
    response.headers['Cache-Control'] = 'no-store'
    response.headers['X-Robots-Tag'] = ROBOTS_TAG

    query = request.query_parameters.except('csv_download_status_cookie').to_query.presence
    @csv_retry_path = [retry_path, query].compact.join('?')
    return false unless require_human_check(return_to: @csv_retry_path)

    if request.post?
      status_cookie = request.request_parameters['csv_download_status_cookie']
      @verified_csv_status_cookie = status_cookie if status_cookie.is_a?(String) && status_cookie.match?(STATUS_COOKIE_PATTERN)
      return true
    end

    @page_title = 'Download CSV'
    @csv_download_path = [path, query].compact.join('?')
    @csv_download_status_cookie = "#{STATUS_COOKIE_PREFIX}#{SecureRandom.hex(16)}"
    render 'shared/csv_download', layout: 'verification', formats: [:html], content_type: 'text/html'
    false
  end

  # Signals acceptance to the page that submitted the form. The browser keeps
  # that page open when the response is a file attachment.
  def signal_csv_download_ready
    return unless response.successful? && response.headers['Content-Disposition'].to_s.start_with?('attachment;')

    cookies[@verified_csv_status_cookie] = { value: 'ready', expires: 1.minute.from_now, secure: request.ssl?, same_site: :strict }
  end
end
