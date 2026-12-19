# frozen_string_literal: true

module CensusRecords
  # Shares complete public Census HTML across workers on the same volume. Live
  # database versions keep bulk writes and edits from reusing stale documents.
  class DetailPageCache
    PUBLIC_ACCESS_KEYS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } << 'people_public').freeze
    RELEASE_VERSION = if (revision = ENV['HF_RELEASE_REVISION'].presence) && revision != 'unknown'
      revision
    else
      SecureRandom.uuid
    end
    private_constant :PUBLIC_ACCESS_KEYS, :RELEASE_VERSION

    def self.enabled?
      ENV['HF_CENSUS_ACTION_CACHE'] == '1'
    end

    # @return [ActiveSupport::Cache::FileStore] The installation's Census document store.
    def self.store
      directory = ENV['HF_CENSUS_ACTION_CACHE_DIR'].presence || Rails.root.join('storage/cache/census-details')
      ActiveSupport::Cache::FileStore.new(directory, expires_in: 10.minutes)
    end

    # Refreshes the settings used to authorize and render public Census HTML.
    # The request can already have an older snapshot from the shared lookup cache.
    def load_public_access
      settings = Setting.where(key: PUBLIC_ACCESS_KEYS).order(:id).select(:id, :key, :value, :input_type, 'xmin::text AS revision')
      values = settings.to_h { |setting| [setting.key, setting.cast_value] }
      Current.settings = Current.settings.except(*PUBLIC_ACCESS_KEYS).merge(values)
      @access_versions = settings.map { |setting| [setting.id, setting.revision, setting.key, setting.value, setting.input_type] }
    end

    # @param record [CensusRecord] A currently readable record from the primary database.
    # @param context [Array] URL origin, mount path, and locale used by the full document.
    # @param locality_choices [Array] The current header locality options.
    # @yieldparam household [Array<CensusRecord>] Reviewed peers used to build the cache key.
    # @yieldreturn [String] The fully rendered public document, called on a cache miss.
    # @return [Array(String, Boolean)] Rendered HTML and whether it was already cached.
    def fetch(record:, context:, locality_choices:)
      # Render the same peer rows that were used to identify this version. A
      # second lookup could see a different household during a concurrent edit.
      household = record.fellows.reviewed.to_a
      dependencies = [RELEASE_VERSION, context, @access_versions, record.attributes,
                      household.map(&:attributes), linked_data(record), locality_choices.size > 1]
      version = Digest::SHA256.hexdigest(Marshal.dump(dependencies))
      # Keep one file per record. A writer on an older snapshot or release may
      # replace the file, but a reader with the current version will miss it.
      key = [record.year, record.id]
      store = self.class.store
      cached = with_cache_io { store.read(key, version:) }
      return [cached, true] if cached

      html = yield household
      with_cache_io { store.write(key, html, version:) }
      [html, false]
    end

    private

    def with_cache_io
      yield
    rescue SystemCallError, IOError => error
      Rails.logger.warn("Could not use Census detail cache: #{error.class}")
      nil
    end

    # The public document uses the linked address, locality label, and person link.
    def linked_data(record)
      building = record.building
      [record.locality&.short_name, building&.name, building&.street_address,
       Setting.can_people_public? && record.person.present?]
    end
  end
end
