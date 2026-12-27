# frozen_string_literal: true

module DetailPages
  # Local assets referenced by the anonymous application head and header.
  # Keep these in sync with the shared layout. Editor-only bundles are excluded.
  module LayoutAssets
    FILES = %w[
      application.js application.css bootstrap.js bootstrap.css
      maps.js maplibre-worker.js logo-hf.png logo-text.png
    ].freeze

    # @return [String] Stable across releases that serve the same asset paths.
    #   A precompiled image has an immutable manifest for the process lifetime.
    #   Live compilation can change the resolved paths between requests.
    def self.version
      return fingerprint if Rails.application.config.assets.compile

      @version ||= fingerprint
    end

    def self.fingerprint
      view = ActionView::Base.empty
      Digest::SHA256.hexdigest(FILES.map { |file| view.asset_path(file) }.to_json)
    end
    private_class_method :fingerprint
  end
end
