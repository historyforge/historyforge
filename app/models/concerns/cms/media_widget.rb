# frozen_string_literal: true

module Cms::MediaWidget
  extend ActiveSupport::Concern

  included do
    has_one_attached :file
  end

  # A multipart blob has no signed ID until the widget has been saved.
  # @return [String, nil] Stable application path for a stored file, independent of the service.
  def url
    return unless file.attached? && file.blob.persisted?

    Rails.application.routes.url_helpers.rails_blob_path(file, only_path: true)
  end

  # Render after persistence so the markup never caches a temporary service URL.
  # @return [String] Current widget markup.
  def html
    render
  end
end
