# frozen_string_literal: true

module Buildings
  # Anonymous detail documents for this record type.
  class DetailPageCache < DetailPages::RecordCache
    # Bump for HTML changes. LayoutAssets tracks fingerprinted layout files.
    HTML_CACHE_VERSION = 8
    RECORD_CLASS = Building
    NAMESPACE = 'buildings-public-detail'
    LOG_LABEL = 'Buildings detail cache'
  end
end
