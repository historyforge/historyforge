# frozen_string_literal: true

module CensusRecords
  # Configures canonical Census detail document keys, settings, and expiration scopes.
  class DetailPageCache
    # Bump when a code change makes cached anonymous Census detail HTML stale,
    # including changes to the shared layout or fingerprinted assets it references.
    HTML_CACHE_VERSION = 8
    HTML_RETENTION = 1.week
    LOG_LABEL = 'Census detail cache'

    class << self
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
      # @param read_only [Boolean] Leave missing generation markers untouched.
      # @return [DetailPages::Cache::Entry] The request's HTML cache entry.
      def capture(year:, id:, context:, jurisdiction: CensusRegistry::FEDERAL_JURISDICTION, read_only: false)
        html_key = [*key(year:, id:, jurisdiction:), 'html', HTML_CACHE_VERSION, context]
        cache.capture(key: html_key, generation_keys: generation_keys(year:, id:, jurisdiction:), read_only:) do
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
      # @return [Boolean] Whether the installation-wide generation expired.
      def expire_all
        invalidate { cache.expire([generation_key]) }
      end

      # @yield Resolve and invalidate the affected generations after a write commits.
      # @return [Boolean] Whether invalidation completed.
      def invalidate(&)
        DetailPages::Invalidation.guard(log_label: LOG_LABEL, &)
      end

      private

      def cache
        DetailPages::Cache.new(
          store: Rails.cache, retention: HTML_RETENTION, logger: Rails.logger, log_label: LOG_LABEL
        )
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
