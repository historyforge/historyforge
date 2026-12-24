# frozen_string_literal: true

module DetailPages
  # Fingerprints the publication settings already loaded for the request.
  module PublicSettings
    KEYS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze

    # Identifies the request settings used to authorize and render the HTML.
    # @return [String] The version used for a cache read or write.
    def self.version
      Digest::SHA256.hexdigest(KEYS.map { |key| Current.settings[key] }.to_json)
    end
  end
end
