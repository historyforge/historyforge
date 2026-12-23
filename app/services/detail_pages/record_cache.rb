# frozen_string_literal: true

module DetailPages
  # Generations and durable recovery for cache families keyed by record ID.
  class RecordCache
    HTML_RETENTION = 1.week

    # Refreshes the visibility and layout settings used by authorization and rendering.
    # @return [Boolean] Whether an invalidation failure suspends this family's cache.
    def self.refresh_public_settings
      PublicSettings.refresh(self::FAILURE_KEY)
    end

    # @param id [Integer, String] The ID as accepted by the model primary key type.
    # @param context [Array] URL origin, mount path, locale, and publication origin.
    # @param read_only [Boolean] Leave missing generation markers untouched.
    # @return [DetailPages::Cache::Entry, nil] The cache entry if the ID can be bound to the primary key.
    def self.capture(id:, context:, read_only: false)
      model = self::RECORD_CLASS
      record_id = model.type_for_attribute(model.primary_key).serialize(id)
      return unless record_id

      key = [*namespace, 'html', self::HTML_CACHE_VERSION, record_id, context]
      cache.capture(key:, generation_keys: [generation_key, generation_key(record_id)], read_only:) do
        PublicSettings.version
      end
    rescue ActiveModel::RangeError
      nil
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
