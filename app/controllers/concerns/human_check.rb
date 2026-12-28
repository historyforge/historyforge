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
  # @return [Boolean] False when the browser must verify. Only JavaScript follows
  #   the GET handoff. A POST redirects with 303 so its body is never replayed.
  def require_human_check(return_to: request.fullpath)
    return true unless human_check_required?

    protect_human_check_response
    check_path = human_check_path(return_to:)
    if request.get? || request.head?
      render 'human_checks/handoff', layout: false, formats: [:html], content_type: 'text/html', locals: { check_path: }
    else
      redirect_to check_path, status: :see_other
    end
    false
  end

  def protect_human_check_response
    no_store
    response.headers['X-Robots-Tag'] = 'noindex, nofollow'
    response.headers['Referrer-Policy'] = 'same-origin'
  end
end
