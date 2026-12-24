# frozen_string_literal: true

module Buildings
  # Anonymous detail documents for this record type.
  class DetailPageCache < DetailPages::RecordCache
    # Bump for changes to cached HTML, its shared layout, or referenced assets.
    HTML_CACHE_VERSION = 6
    RECORD_CLASS = Building
    NAMESPACE = 'buildings-public-detail'
    LOG_LABEL = 'Buildings detail cache'
  end
end
