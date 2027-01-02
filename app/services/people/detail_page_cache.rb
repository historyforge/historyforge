# frozen_string_literal: true

module People
  # Anonymous detail documents for this record type.
  class DetailPageCache < DetailPages::RecordCache
    # Bump for HTML changes. LayoutAssets tracks fingerprinted layout files.
    HTML_CACHE_VERSION = 10
    RECORD_CLASS = Person
    NAMESPACE = 'people-public-detail'
    LOG_LABEL = 'People detail cache'
  end
end
