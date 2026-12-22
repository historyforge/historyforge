# frozen_string_literal: true

module DetailPages
  # Generations and durable recovery for cache families keyed by record ID.
  class RecordCache
    HTML_RETENTION = 1.week

    def self.suspended?
      PublicSettings.refresh(self::FAILURE_KEY)
    end

    # @param id [Integer, String] The persisted record ID.
    # @param context [Array] URL origin, mount path, locale, and publication origin.
    def self.capture(id:, context:)
      record_id = Integer(id)
      key = [*namespace, 'html', self::HTML_CACHE_VERSION, record_id, context]
      cache.capture(key:, generation_keys: [generation_key, generation_key(record_id)]) do
        PublicSettings.version
      end
    end

    # @param ids [Enumerable<Integer>] Record IDs whose pages are stale.
    def self.expire_records(ids)
      ids = ids.compact.uniq
      return if ids.empty?

      invalidate do
        ids.each_slice(1000) { |batch| cache.expire(batch.map { |id| generation_key(id) }) }
      end
    end

    # @param recover [Boolean] Clear observed suspensions after successful expiration.
    def self.expire_all(recover: false)
      expire = -> { invalidate { cache.expire([generation_key]) } }
      recover ? invalidation.recover(&expire) : expire.call
    end

    def self.invalidate(&)
      invalidation.guard(&)
    end

    def self.cache
      Cache.new(store: Rails.cache, retention: HTML_RETENTION, logger: Rails.logger, log_label: self::LOG_LABEL)
    end
    private_class_method :cache

    def self.invalidation
      Invalidation.new(failure_key: self::FAILURE_KEY, logger: Rails.logger, log_label: self::LOG_LABEL)
    end
    private_class_method :invalidation

    def self.namespace
      database = ApplicationRecord.connection_db_config
      installation = ENV['BASE_URL'].presence || [database.host, database.configuration_hash[:port], database.database]
      [self::NAMESPACE, installation]
    end
    private_class_method :namespace

    def self.generation_key(scope = 'all')
      [*namespace, 'generation', scope]
    end
    private_class_method :generation_key
  end
end
