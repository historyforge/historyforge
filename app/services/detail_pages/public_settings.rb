# frozen_string_literal: true

module DetailPages
  # Refreshes shared public layout and visibility settings from the primary database.
  module PublicSettings
    KEYS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze

    # Replace publication settings in the request snapshot with their current values.
    # @return [Hash] The refreshed settings snapshot, including unrelated settings.
    def self.refresh
      rows = Setting.uncached { Setting.where(key: KEYS).order(:id).to_a }
      settings = rows.to_h { |setting| [setting.key, setting.cast_value] }
      Current.settings = Current.settings.except(*KEYS).merge(settings)
    end

    # Identifies the freshly loaded settings used to authorize and render the HTML.
    # @return [String] The version used for a cache read or write.
    def self.version
      Digest::SHA256.hexdigest(KEYS.map { |key| Current.settings[key] }.to_json)
    end
  end
end
