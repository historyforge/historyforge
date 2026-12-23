# frozen_string_literal: true

module People
  # Anonymous detail documents for this record type.
  class DetailPageCache < DetailPages::RecordCache
    # Bump for changes to cached HTML, its shared layout, or referenced assets.
    HTML_CACHE_VERSION = 8
    RECORD_CLASS = Person
    NAMESPACE = 'people-public-detail'
    FAILURE_KEY = '__people_detail_cache_invalidation_failed'
    LOG_LABEL = 'People detail cache'
  end
end
