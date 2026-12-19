# frozen_string_literal: true

require 'cgi'

module CensusRecords
  # Cache identities and expiration for canonical anonymous Census detail pages.
  class DetailPageCache
    HTML_RETENTION = 3.days
    FAILURE_KEY = '__census_detail_cache_invalidation_failed'
    PUBLIC_SETTINGS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze
    CacheWriteFailed = Class.new(StandardError)
    DEVELOPMENT_RELEASE = SecureRandom.uuid if Rails.env.development?
    private_constant :DEVELOPMENT_RELEASE if Rails.env.development?

    class << self
      def enabled?
        return false unless ENV['HF_CENSUS_ACTION_CACHE'] == '1'

        !Rails.env.development? || Rails.application.config.action_controller.perform_caching
      end

      # Development uses the reloadable service's lifetime when a release ID
      # has not been supplied by a deploy.
      # @return [String, nil] The release namespace for cached HTML.
      def release
        revision = ENV['HF_RELEASE_REVISION'].presence
        return revision if revision && revision != 'unknown'

        DEVELOPMENT_RELEASE if Rails.env.development?
      end

      # HTML is stored apart from the shared invalidation markers.
      # @param revision [String, nil] The release captured by the request.
      # @return [ActiveSupport::Cache::Store]
      def html_store(revision:)
        directory = html_directory(revision)
        directory ? ActiveSupport::Cache::FileStore.new(directory) : store
      end

      # Removes obsolete Census HTML directories after the new revision starts.
      # @return [Integer] The number of revision directories removed.
      def prune_releases
        current = html_directory(release)
        return 0 unless current&.parent&.directory?

        current.parent.glob('release-*').count do |directory|
          next false if directory == current || directory.symlink? || !directory.directory?

          FileUtils.rm_r(directory, secure: true)
          true
        rescue Errno::ENOENT
          false
        end
      end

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
        keys.map do |marker|
          generations.fetch(marker) { store.fetch(marker, expires_in: 2 * HTML_RETENTION) { SecureRandom.uuid } }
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
            expire_markers(batch.map { |id| generation_keys(year:, id:).last })
          end
        end
      end

      # Expires all canonical details for the given year in this installation.
      def expire_year(year:)
        invalidate { expire_markers([generation_key(Integer(year))]) }
      end

      # Expires every canonical Census detail in this installation.
      # @param recover [Boolean] Clear suspended-cache markers observed before a successful global expiration.
      def expire_all(recover: false)
        failures = Setting.where(key: FAILURE_KEY).ids if recover
        expired = invalidate { expire_markers([generation_key]) }
        Setting.where(key: FAILURE_KEY, id: failures).delete_all if recover && expired
        expired
      end

      # @yield Resolve and invalidate the affected generations after a write commits.
      # @return [Boolean] Whether invalidation completed.
      def invalidate
        yield
        true
      rescue SystemCallError, IOError, CacheWriteFailed, ActiveRecord::ActiveRecordError => error
        Rails.logger.error("Census detail cache invalidation failed: #{error.class}")
        # Persist independently of the FileStore so all workers bypass even
        # when the stale files are still readable. A global purge clears it.
        now = Time.current
        Setting.insert_all!([{ key: FAILURE_KEY, value: '1', created_at: now, updated_at: now }])
        false
      end

      private

      def html_directory(revision)
        return unless revision && store.is_a?(ActiveSupport::Cache::FileStore)

        Pathname.new(store.cache_path).join('census-html', "release-#{CGI.escape(revision)}")
      end

      def expire_markers(keys)
        if store.is_a?(ActiveSupport::Cache::FileStore)
          # A verified write detects permission and mount errors for which
          # FileStore can report a missing file during deletion.
          keys.each do |key|
            raise CacheWriteFailed unless store.write(key, SecureRandom.uuid, expires_in: 2 * HTML_RETENTION)
          end
        else
          store.delete_multi(keys)
        end
      end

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

    # @param context [Array] Mount path, URL origin, and locale for generated markup.
    def initialize(year:, id:, context:)
      revision = self.class.release
      @html_store = self.class.html_store(revision:)
      @key = [*self.class.key(year:, id:), 'html', revision, context]
      @generations = self.class.version(year:, id:)
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Census detail cache generation read failed: #{error.class}")
    end

    # @return [Boolean] Whether this request has a generation snapshot.
    def ready?
      @generations.present?
    end

    # @return [String, nil] Cached public HTML, or a cache miss.
    def read
      @html_store.read(@key, version: html_version)
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Census detail cache HTML read failed: #{error.class}")
      @generations = nil
    end

    # @param html [String] The complete, successfully rendered public page.
    # @return [Boolean] Whether the HTML was stored.
    def write(html)
      return true if @html_store.write(@key, html, version: html_version, expires_in: HTML_RETENTION)

      raise CacheWriteFailed
    rescue SystemCallError, IOError, CacheWriteFailed => error
      Rails.logger.warn("Census detail cache population failed: #{error.class}")
      false
    end

    private

    def html_version
      [*@generations, Setting.can_people_public?].join('/')
    end
  end
end
