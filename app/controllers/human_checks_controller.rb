# frozen_string_literal: true

# Exchanges a single-use Google response for a fixed lifetime in the encrypted
# Rails session. Each tab carries its own destination through the challenge.
class HumanChecksController < ApplicationController
  include HumanCheck

  ACTION = 'human_check'
  LIFETIME = 24.hours

  layout 'verification'
  before_action :prepare_check

  def show; end

  # Only the POST body can supply the verification token. Neither this pass nor
  # the return destination grants access to otherwise restricted records.
  def create
    token = request.request_parameters['human_check_token']
    if token.is_a?(String) && token.present? &&
       verify_recaptcha(response: token, action: ACTION, minimum_score: 0.5, secret_key: @secret_key)
      session[:human_verified_until] = LIFETIME.from_now.to_i
      resume_visit
    else
      flash.delete(:recaptcha_error)
      verification_error('We could not verify your browser. Please try again or sign in.', :unprocessable_content)
    end
  rescue Recaptcha::RecaptchaError => error
    Rails.error.report(error, handled: true)
    verification_error('Browser verification is temporarily unavailable. Please try again later or sign in.', :service_unavailable)
  end

  private

  def prepare_check
    protect_human_check_response
    @page_title = 'Checking your browser'
    @return_to = local_destination
    return head :bad_request unless @return_to
    return resume_visit unless human_check_required?

    @site_key = AppConfig[:recaptcha_site_key]
    @secret_key = AppConfig[:recaptcha_secret_key]
  end

  # @return [String, nil] A root-relative URL on this site. Reject protocol-
  #   relative paths, browser backslash normalization and recursive checks.
  def local_destination
    path = params[:return_to]
    return unless path.is_a?(String) && path.start_with?('/') && !path.start_with?('//')
    return if path.include?('\\') || URI.parse(path).path == human_check_path

    url_from(path)
  rescue URI::InvalidURIError
    nil
  end

  # The scripted POST replaces the challenge in browser history. An ordinary
  # form submission or an already-cleared GET resumes via HTTP redirect.
  def resume_visit
    return render json: { destination: @return_to } if request.post? && request.xhr?

    redirect_to @return_to, allow_other_host: false, status: :see_other
  end

  def verification_error(message, status)
    return render(json: { error: message }, status:) if request.xhr?

    @error = message
    render :show, status:
  end
end
