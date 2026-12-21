# frozen_string_literal: true

module CensusRecords
  # Configures canonical Census detail document keys, settings, and expiration scopes.
  class DetailPageCache
    # Bump when a code change makes cached anonymous Census detail HTML stale,
    # including changes to the shared layout or fingerprinted assets it references.
    HTML_CACHE_VERSION = 2
    HTML_RETENTION = 1.week
    FAILURE_KEY = '__census_detail_cache_invalidation_failed'
    PUBLIC_SETTINGS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze
    LOG_LABEL = 'Census detail cache'

    class << self
      # Refreshes public layout and access settings from the primary database.
      # @return [Boolean] Whether a store failure has suspended cache delivery.
      def refresh_public_settings
        keys = [*PUBLIC_SETTINGS, FAILURE_KEY]
        rows = Setting.uncached { Setting.where(key: keys).order(:id).to_a }
        settings = rows.to_h { |setting| [setting.key, setting.cast_value] }
        Current.settings = Current.settings.except(*keys).merge(settings.slice(*PUBLIC_SETTINGS))
        settings.key?(FAILURE_KEY)
      end

      # @param year [Integer, String] A supported Census year.
      # @param id [Integer, String] The persisted record ID.
      # @param jurisdiction [String] The schedule jurisdiction in the canonical URL.
      # @return [Array] Installation namespace followed by the canonical route path.
      def key(year:, id:, jurisdiction: CensusRegistry::FEDERAL_JURISDICTION)
        path = Rails.application.routes.url_helpers.census_record_path(jurisdiction:, year: Integer(year), id: Integer(id))
        [*namespace, path]
      end

      # @return [Array<Array>] Installation, year, and record generation keys.
      def generation_keys(year:, id:, jurisdiction: CensusRegistry::FEDERAL_JURISDICTION)
        [generation_key, generation_key(Integer(year)), generation_key(key(year:, id:, jurisdiction:).last)]
      end

      # @return [Array<String>] Installation, year, and record generation values.
      def version(year:, id:, jurisdiction: CensusRegistry::FEDERAL_JURISDICTION)
        cache.generations(generation_keys(year:, id:, jurisdiction:))
      end

      # Takes the generation snapshot before the controller refreshes public settings.
      # @param context [Array] URL origin, mount path, locale, and publication configuration.
      # @return [DetailPages::Cache::Entry] The request's HTML cache entry.
      def capture(year:, id:, context:, jurisdiction: CensusRegistry::FEDERAL_JURISDICTION)
        html_key = [*key(year:, id:, jurisdiction:), 'html', HTML_CACHE_VERSION, context]
        cache.capture(key: html_key, generation_keys: generation_keys(year:, id:, jurisdiction:)) do
          Setting.can_people_public?
        end
      end

      # Expires one record immediately. Model and bulk callers schedule this after commit.
      def expire_record(year:, id:)
        expire_records(year:, ids: [id])
      end

      # @param ids [Enumerable<Integer>] Record IDs from one Census year.
      def expire_records(year:, ids:)
        invalidate do
          ids.each_slice(1000) do |batch|
            cache.expire(batch.map { |id| generation_keys(year:, id:).last })
          end
        end
      end

      # Expires all canonical details for the given year in this installation.
      def expire_year(year:)
        invalidate { cache.expire([generation_key(Integer(year))]) }
      end

      # Expires every canonical Census detail in this installation.
      # @param recover [Boolean] Clear suspended-cache markers observed before a successful global expiration.
      def expire_all(recover: false)
        expire = -> { invalidate { cache.expire([generation_key]) } }
        recover ? invalidation.recover(&expire) : expire.call
      end

      # @yield Resolve and invalidate the affected generations after a write commits.
      # @return [Boolean] Whether invalidation completed.
      def invalidate(&)
        invalidation.guard(&)
      end

      private

      def cache
        DetailPages::Cache.new(
          store: Rails.cache, retention: HTML_RETENTION, logger: Rails.logger, log_label: LOG_LABEL
        )
      end

      def invalidation
        DetailPages::Invalidation.new(failure_key: FAILURE_KEY, logger: Rails.logger, log_label: LOG_LABEL)
      end

      def namespace
        database = CensusRecord.connection_db_config
        installation = ENV['BASE_URL'].presence || [database.host, database.configuration_hash[:port], database.database]
        ['census-public-detail', installation]
      end

      def generation_key(scope = 'all')
        [*namespace, 'generation', scope]
      end
    end
  end
end
