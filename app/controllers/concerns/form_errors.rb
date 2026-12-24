# frozen_string_literal: true

module FormErrors
  extend ActiveSupport::Concern

  private

  # Redisplays invalid forms as HTML with status 422 for Turbo. Clients that
  # cannot receive the HTML form get an empty 406 response.
  #
  # @param action [Symbol] The action to render (:new, :edit, etc.)
  # @param options [Hash] Additional options to pass to render
  # @example
  #   if @record.save
  #     redirect_to @record
  #   else
  #     render_form_with_errors(:new)
  #   end
  def render_form_with_errors(action, **options)
    render_html_template({ action: action, status: :unprocessable_content }.merge(options))
  end
end

