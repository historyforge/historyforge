# frozen_string_literal: true

module DetailPages
  # Refreshes shared public layout and visibility settings from the primary database.
  module PublicSettings
    KEYS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze

    # @return [Boolean] Whether the given cache family has been suspended.
    def self.refresh(failure_key)
      keys = [*KEYS, failure_key]
      rows = Setting.uncached { Setting.where(key: keys).order(:id).to_a }
      settings = rows.to_h { |setting| [setting.key, setting.cast_value] }
      Current.settings = Current.settings.except(*keys).merge(settings.slice(*KEYS))
      settings.key?(failure_key)
    end

    # Identifies the freshly loaded settings used to authorize and render the HTML.
    # @return [String] The version used for a cache read or write.
    def self.version
      Digest::SHA256.hexdigest(KEYS.map { |key| Current.settings[key] }.to_json)
    end
  end
end
