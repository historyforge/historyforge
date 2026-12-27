# frozen_string_literal: true

# A successful check covers public searches and downloads on this installation.
# The session can outlive the pass. Reading it never extends the deadline.
module HumanCheck
  extend ActiveSupport::Concern

  private

  # Skipping an unconfigured check never issues a pass. Enabling reCAPTCHA
  # takes effect on the next protected request, even for an existing session.
  def human_check_required?
    return false if user_signed_in? || !AppConfig.recaptcha_configured?

    deadline = session[:human_verified_until]
    deadline.nil? || deadline <= Time.current.to_i
  end

  # @param return_to [String] Local GET destination, including search criteria.
  # @return [Boolean] False once the response redirects to the check. A POST
  #   resumes at its GET form so the browser never replays the request body.
  def require_human_check(return_to: request.fullpath)
    return true unless human_check_required?

    no_store
    redirect_to human_check_path(return_to:), status: request.get? || request.head? ? :found : :see_other
    false
  end
end
