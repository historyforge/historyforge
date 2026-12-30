# frozen_string_literal: true

module DetailPages
  # Classify FileStore documents against one release and generation snapshot.
  # The key contains release identifiers. The serialized entry holds the
  # independent PostgreSQL generation tokens and settings fingerprint.
  class FileStorePriority
    GRACE = 15.minutes
    DEPLOYMENT_KEY = 'detail-page-deployment'
    DETAIL_KEY = /\A(people|buildings|census)-public-detail%2F/
    RECORD_VERSION = %r{\A.+?/html/(\d+)/\d+/}
    CENSUS_VERSION = %r{\A.+?//census/[a-z0-9-]+/\d{4}/\d+/html/(\d+)/}

    # Called at the end of predeploy. Old documents may still be in use even
    # if their last write predates the rollout by several days.
    def self.mark_deployment(store)
      return unless store.is_a?(ActiveSupport::Cache::FileStore)

      raise 'Could not mark FileStore deployment' unless store.write(DEPLOYMENT_KEY, true, expires_in: GRACE)
    end

    def initialize(store, cutoff:)
      @store = store
      @root = File.expand_path(store.cache_path)
      @recent = cutoff - GRACE
      @rolling = store.exist?(DEPLOYMENT_KEY)
      @layout = LayoutAssets.version
      @versions = {
        'people' => People::DetailPageCache::HTML_CACHE_VERSION.to_s,
        'buildings' => Buildings::DetailPageCache::HTML_CACHE_VERSION.to_s,
        'census' => CensusRecords::DetailPageCache::HTML_CACHE_VERSION.to_s
      }
      @generations = GenerationSnapshot.load
    end

    # @return [:invalidated, :ordinary, :protected] An independently retired
    #   generation takes precedence even during deployment grace.
    def classify(path, mtime)
      # FileStore shards by two directories, then splits long encoded keys
      # at arbitrary bytes, including inside the final digest or a %2F.
      encoded = path.delete_prefix(@root).split('/', 4).last.delete('/')
      return :protected if encoded == DEPLOYMENT_KEY

      family = DETAIL_KEY.match(encoded)
      return :ordinary unless family

      mismatch = obsolete_release?(encoded.gsub('%2F', '/'), family[1])
      return :invalidated if mismatch && !@rolling && mtime < @recent
      return :invalidated if retired_generation?(path)

      mismatch ? :protected : :ordinary
    end

    private

    def obsolete_release?(key, family)
      digest = key[%r{/([0-9a-f]{64})\z}, 1]
      version = key[family == 'census' ? CENSUS_VERSION : RECORD_VERSION, 1]
      return false unless digest && version

      digest != @layout || version != @versions.fetch(family)
    end

    # FileStore's public read discards the version. Use the configured Rails
    # decoder so the compressed HTML stays unexpanded.
    def retired_generation?(path)
      entry = @store.send(:deserialize_entry, File.binread(path))
      entry.is_a?(ActiveSupport::Cache::Entry) && @generations.invalidated?(entry.version)
    end
  end
end
