# frozen_string_literal: true

module People
  # Cache identities and expiration for canonical anonymous Person detail pages.
  module DetailPageCache
    # Bump for changes to cached HTML, its shared layout, or referenced assets.
    HTML_CACHE_VERSION = 3
    HTML_RETENTION = 1.week
    FAILURE_KEY = '__people_detail_cache_invalidation_failed'
    LOG_LABEL = 'People detail cache'

    def self.suspended?
      DetailPages::PublicSettings.refresh(FAILURE_KEY)
    end

    # @param id [Integer, String] The Person ID as accepted by Active Record.
    # @param context [Array] URL origin, mount path, locale, and publication origin.
    # @param read_only [Boolean] Leave missing generation markers untouched.
    # @return [DetailPages::Cache::Entry, nil] The cache entry if the ID can be bound to a primary key.
    def self.capture(id:, context:, read_only: false)
      record_id = Person.type_for_attribute(Person.primary_key).serialize(id)
      return unless record_id

      key = [*namespace, 'html', HTML_CACHE_VERSION, record_id, context]
      cache.capture(key:, generation_keys: [generation_key, generation_key(record_id)], read_only:) do
        DetailPages::PublicSettings.version
      end
    rescue ActiveModel::RangeError
      nil
    end

    # @param ids [Enumerable<Integer>] Person IDs whose pages are stale.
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
      DetailPages::Cache.new(store: Rails.cache, retention: HTML_RETENTION, logger: Rails.logger, log_label: LOG_LABEL)
    end
    private_class_method :cache

    def self.invalidation
      DetailPages::Invalidation.new(failure_key: FAILURE_KEY, logger: Rails.logger, log_label: LOG_LABEL)
    end
    private_class_method :invalidation

    def self.namespace
      database = Person.connection_db_config
      installation = ENV['BASE_URL'].presence || [database.host, database.configuration_hash[:port], database.database]
      ['people-public-detail', installation]
    end
    private_class_method :namespace

    def self.generation_key(scope = 'all')
      [*namespace, 'generation', scope]
    end
    private_class_method :generation_key
  end
end
