# frozen_string_literal: true

module DetailPages
  # Stores rendered HTML under caller-supplied keys and generation markers.
  class Cache
    WriteFailed = Class.new(StandardError)

    # @return [ActiveSupport::Cache::Store] The installation's document store.
    #   Other Rails cache consumers, including settings and sitemaps, stay independent.
    def self.store
      Rails.application.config.x.detail_pages.fetch(:html_store) { Rails.cache }
    end

    # @return [Boolean] Whether this environment serves cached detail documents.
    def self.enabled?
      ENV['HF_ACTION_CACHE'] == '1' &&
        (!Rails.env.development? || Rails.application.config.action_controller.perform_caching)
    end

    # @param store [ActiveSupport::Cache::Store] Shared by rendering and invalidating processes.
    # @param retention [ActiveSupport::Duration] Lifetime of each HTML entry.
    def initialize(store:, retention:, logger:, log_label:)
      @store = store
      @retention = retention
      @logger = logger
      @log_label = log_label
    end

    # Capture before loading historical records. A version component can represent request settings.
    # @param read_only [Boolean] Use stored markers without creating any that are missing.
    # @yieldreturn [Object] Optional version component from the request's settings.
    # @return [Entry] Unavailable when generations cannot be read or a read-only snapshot is missing.
    def capture(key:, generation_keys:, read_only: false, &version_context)
      Entry.new(
        store: @store, retention: @retention, logger: @logger, log_label: @log_label,
        key: [*key, LayoutAssets.version],
        generations: read_generations(generation_keys, read_only:), version_context:
      )
    end

    private

    def read_generations(keys, read_only:)
      Generations.fetch(keys, read_only:)
    rescue ActiveRecord::QueryAborted, ActiveRecord::LockWaitTimeout => error
      @logger.warn("#{@log_label} generation read failed: #{error.class}")
      nil
    end

    # Uses the captured generations for both reads and writes, including late renders.
    class Entry
      def initialize(store:, retention:, logger:, log_label:, key:, generations:, version_context:)
        @store = store
        @retention = retention
        @logger = logger
        @log_label = log_label
        @key = key
        @generations = generations
        @version_context = version_context
      end

      # @return [Boolean] Whether this request can still use its generation snapshot.
      def ready?
        @generations.present?
      end

      # @return [String, nil] Installation-wide token captured before reading
      #   the document, or nil when a cache failure invalidated the snapshot.
      def installation_generation
        @generations.fetch(0) if ready?
      end

      # @return [String, nil] Cached HTML, or nil when missing or unreadable.
      def read
        @store.read(@key, version: version)
      rescue SystemCallError, IOError => error
        @logger.warn("#{@log_label} HTML read failed: #{error.class}")
        @generations = nil
      end

      # @param html [String] Complete, successfully rendered document.
      # @return [Boolean] Whether the HTML was stored.
      def write(html)
        return true if @store.write(@key, html, version: version, expires_in: @retention)

        raise WriteFailed
      rescue SystemCallError, IOError, WriteFailed => error
        @logger.warn("#{@log_label} population failed: #{error.class}")
        false
      end

      private

      def version
        [*@generations, *@version_context&.call].join('/')
      end
    end
  end
end
