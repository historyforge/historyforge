# frozen_string_literal: true

module CensusRecords
  # Configures canonical Census detail document keys, settings, and expiration scopes.
  class DetailPageCache
    # Bump when a code change makes cached anonymous Census detail HTML stale,
    # including changes to the shared layout or fingerprinted assets it references.
    HTML_CACHE_VERSION = 6
    HTML_RETENTION = 1.week
    LOG_LABEL = 'Census detail cache'

    class << self
      # @param definition [CensusDefinition] The record's schedule.
      # @param id [Integer, String] The persisted record ID.
      # @return [Array<Array>] Installation, year, schedule, and record generation keys.
      def generation_keys(definition:, id:)
        document_generation_keys(definition, record_path(definition, id))
      end

      # @return [Array<String>] Installation, year, schedule, and record generation values.
      def version(definition:, id:)
        DetailPages::Generations.fetch(generation_keys(definition:, id:))
      end

      # Captures the document generations and versions HTML by the request publication settings.
      # @param definition [CensusDefinition] The schedule selected by the request.
      # @param context [Array] URL origin, mount path, locale, and publication configuration.
      # @param read_only [Boolean] Leave missing generation markers untouched.
      # @return [DetailPages::Cache::Entry] The request's HTML cache entry.
      def capture(definition:, id:, context:, read_only: false)
        path = record_path(definition, id)
        html_key = [*namespace, path, 'html', HTML_CACHE_VERSION, context]
        cache.capture(key: html_key, generation_keys: document_generation_keys(definition, path), read_only:) do
          DetailPages::PublicSettings.version
        end
      end

      # Expires one record immediately. Model and bulk callers schedule this after commit.
      def expire_record(definition:, id:)
        expire_records(definition:, ids: [id])
      end

      # @param definition [CensusDefinition] The schedule containing the records.
      # @param ids [Enumerable<Integer>] Record IDs from that schedule.
      def expire_records(definition:, ids:)
        invalidate do
          ids.each_slice(1000) do |batch|
            DetailPages::Generations.expire(batch.map { |id| generation_key(record_path(definition, id)) })
          end
        end
      end

      # Expires all schedules for the given year in this installation.
      def expire_year(year:)
        invalidate { DetailPages::Generations.expire([generation_key(Integer(year))]) }
      end

      # @param definition [CensusDefinition] The single schedule to expire.
      # @return [Boolean] Whether the schedule generation expired.
      def expire_schedule(definition:)
        invalidate { DetailPages::Generations.expire([schedule_generation_key(definition)]) }
      end

      # Expires every canonical Census detail in this installation.
      # @return [Boolean] Whether the installation-wide generation expired.
      def expire_all
        invalidate { DetailPages::Generations.expire([generation_key('all')]) }
      end

      # @yield Resolve and invalidate the affected generations after a write commits.
      # @return [Boolean] Whether invalidation completed.
      def invalidate(&)
        DetailPages::Invalidation.guard(log_label: LOG_LABEL, &)
      end

      private

      def record_path(definition, id)
        Rails.application.routes.url_helpers.census_record_path(**definition.route_options, id: Integer(id))
      end

      def document_generation_keys(definition, path)
        [
          generation_key('all'),
          generation_key(definition.year),
          schedule_generation_key(definition),
          generation_key(path)
        ]
      end

      def schedule_generation_key(definition)
        generation_key('schedule', definition.id)
      end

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

      def generation_key(*scope)
        [*namespace, 'generation', *scope]
      end
    end
  end
end
