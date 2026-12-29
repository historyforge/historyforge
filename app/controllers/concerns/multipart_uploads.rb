# frozen_string_literal: true

module MultipartUploads
  extend ActiveSupport::Concern

  included do
    rescue_from MediaUpload::Invalid do |error|
      respond_to do |format|
        format.turbo_stream { render_upload_alert(error.message) }
        format.any { render plain: error.message, status: :unprocessable_content }
      end
    end
  end

  private

  # Update just the alert region so pending file inputs stay in the DOM.
  def render_upload_alert(message)
    alert = helpers.tag.div(message, class: 'alert alert-danger', role: 'alert')
    render turbo_stream: turbo_stream.update('alerts', alert), status: :unprocessable_content
  end
end
