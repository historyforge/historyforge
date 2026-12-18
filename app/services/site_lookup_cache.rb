# frozen_string_literal: true

# Shares small, rebuildable lookups on the installation's persistent volume.
module SiteLookupCache
  EXPIRY = 10.minutes
  RESTRICTED_EXPIRY = 1.minute

  class << self
    # @return [Pathname, nil] A writable directory shared by the site's web instances.
    def directory
      configured = ENV['HF_SITE_LOOKUP_CACHE_DIR'].presence
      return Pathname.new(configured) if configured

      Rails.root.join('storage/site-lookups') if Rails.env.production?
    end

    # @yieldreturn [Array, Hash] The lookup data. An empty array is a cached miss.
    def fetch(key, restricted: false)
      path = entry_directory(restricted)
      return yield unless path

      store = file_store(path, restricted:)
      cached = store.read(key)
      return cached if cached
      # A cold read inside a transaction may see data that will roll back.
      return yield if ApplicationRecord.current_transaction.open?

      with_lock(path) { store.fetch(key) { yield } }
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Could not read site lookup cache: #{error.class}")
      yield
    end

    # @yieldreturn [Array] Fresh lookup data from the database after commit.
    def refresh(key)
      path = directory
      return unless path

      with_lock(path) { file_store(path, restricted: false).write(key, yield) }
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Could not refresh site lookup cache: #{error.class}")
    end

    # Invalidates a committed edit across all processes sharing the cache directory.
    def expire(key, restricted: false)
      path = entry_directory(restricted)
      return unless path

      with_lock(path) { file_store(path, restricted:).delete(key) }
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Could not expire site lookup cache: #{error.class}")
    end

    private

    # Settings can contain credentials. Keep them in a per-site directory that
    # only the application UID can access, even on a more loosely mounted volume.
    def entry_directory(restricted)
      root = directory
      return root unless root && restricted

      path = root.join('restricted')
      FileUtils.mkdir_p(path, mode: 0o700) unless path.directory?
      stat = path.stat
      raise Errno::EACCES unless stat.uid == Process.euid && (stat.mode & 0o077).zero? && path.writable?

      path
    end

    def file_store(path, restricted:)
      expiry = restricted ? RESTRICTED_EXPIRY : EXPIRY
      ActiveSupport::Cache::FileStore.new(path.join('v1'), expires_in: expiry)
    end

    # Serialize fills and refreshes across processes so a cold read cannot
    # write an older result after an admin edit has refreshed the same store.
    def with_lock(path)
      FileUtils.mkdir_p(path)
      File.open(path.join('refresh.lock'), File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end
  end
end
