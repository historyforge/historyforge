# frozen_string_literal: true

module CensusRecords
  # Cache identities and expiration for canonical anonymous Census detail bodies.
  class DetailPageCache
    class << self
      # @param year [Integer, String] A supported Census year.
      # @param id [Integer, String] The persisted record ID.
      # @return [Array] Installation namespace followed by the canonical route path.
      def key(year:, id:)
        [*namespace, Rails.application.routes.url_helpers.census_record_path(year: Integer(year), id: Integer(id))]
      end

      # @return [Array<Array>] Installation, year, and record generation keys.
      def generation_keys(year:, id:)
        [generation_key, generation_key(Integer(year)), generation_key(key(year:, id:).last)]
      end

      # Capture before loading the document or its authorization state. An in-flight
      # render can only publish under the generations it captured. Evicted markers
      # receive fresh values so surviving HTML cannot be made current again.
      # @return [Array<String>] The version to use for both cache reads and writes.
      def version(year:, id:)
        keys = generation_keys(year:, id:)
        generations = store.read_multi(*keys)
        keys.map { |marker| generations.fetch(marker) { store.fetch(marker) { SecureRandom.uuid } } }
      end

      # Expires one record immediately. Model and bulk callers schedule this after commit.
      def expire_record(year:, id:)
        expire_records(year:, ids: [id])
      end

      # @param ids [Enumerable<Integer>] Record IDs from one Census year.
      def expire_records(year:, ids:)
        ids.each_slice(1000) do |batch|
          store.delete_multi(batch.map { |id| generation_keys(year:, id:).last })
        end
      end

      # Expires all canonical details for the given year in this installation.
      def expire_year(year:)
        store.delete(generation_key(Integer(year)))
      end

      # Expires every canonical Census detail in this installation.
      def expire_all
        store.delete(generation_key)
      end

      private

      def namespace
        database = CensusRecord.connection_db_config
        installation = ENV['BASE_URL'].presence || [database.host, database.configuration_hash[:port], database.database]
        ['census-public-detail', installation]
      end

      def generation_key(scope = 'all')
        [*namespace, 'generation', scope]
      end

      def store
        Rails.cache
      end
    end
  end
end
