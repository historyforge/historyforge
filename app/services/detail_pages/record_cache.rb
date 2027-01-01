# frozen_string_literal: true

module DetailPages
  # Cache keys and generations for detail documents keyed by record ID.
  class RecordCache
    HTML_RETENTION = 1.week

    # @param id [Integer, String] The ID as accepted by the model primary key type.
    # @param context [Array] URL origin, mount path, locale, publication origin and citation publisher.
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
        ids.each_slice(1000) { |batch| Generations.expire(batch.map { |id| generation_key(id) }) }
      end
    end

    # @return [Boolean] Whether the installation-wide generation expired.
    def self.expire_all
      invalidate { Generations.expire([generation_key]) }
    end

    def self.invalidate(&)
      Invalidation.guard(log_label: self::LOG_LABEL, &)
    end

    def self.cache
      Cache.new(store: Rails.cache, retention: HTML_RETENTION, logger: Rails.logger, log_label: self::LOG_LABEL)
    end
    private_class_method :cache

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
