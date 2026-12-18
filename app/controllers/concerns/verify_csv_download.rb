# frozen_string_literal: true

module VerifyCsvDownload
  ACTION = 'csv_download'

  private

  # Renders a challenge for a download link and allows generation only after a
  # successful POST. The response token comes from the form body.
  # @param path [String] The local route that accepts the download POST.
  # @return [Boolean] Whether the caller can generate the CSV.
  def verify_csv_download(path:)
    response.headers['Cache-Control'] = 'no-store'
    @csv_site_key = AppConfig[:recaptcha_site_key]
    secret_key = AppConfig[:recaptcha_secret_key]
    if @csv_site_key.blank? || secret_key.blank?
      render_csv_challenge('CSV downloads are temporarily unavailable.', status: :service_unavailable)
      return false
    end

    query = request.query_parameters.except('csv_recaptcha_token').to_query
    @csv_download_path = [path, query.presence].compact.join('?')
    token = request.request_parameters['csv_recaptcha_token']
    if request.post?
      return true if token.is_a?(String) && token.present? &&
        verify_recaptcha(response: token, action: ACTION, minimum_score: 0.5, secret_key:)

      render_csv_challenge('Verification failed. Please try again.', status: :unprocessable_content)
    else
      render_csv_challenge
    end
    false
  rescue Recaptcha::RecaptchaError
    render_csv_challenge('Verification is temporarily unavailable. Please try again.', status: :service_unavailable)
    false
  end

  def render_csv_challenge(message = nil, status: :ok)
    @page_title = 'Download CSV'
    @csv_verification_message = message
    render 'shared/csv_download', formats: [:html], content_type: 'text/html', status:
  end
end
