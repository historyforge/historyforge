# frozen_string_literal: true

module MultipartUploads
  extend ActiveSupport::Concern

  included do
    rescue_from MediaUpload::Invalid do |error|
      respond_to do |format|
        format.turbo_stream do
          alert = helpers.tag.div(error.message, class: 'alert alert-danger', role: 'alert')
          render turbo_stream: turbo_stream.update('alerts', alert), status: :unprocessable_content
        end
        format.any { render plain: error.message, status: :unprocessable_content }
      end
    end
  end
end
