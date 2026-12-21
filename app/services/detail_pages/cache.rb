# frozen_string_literal: true

module DetailPages
  # Stores rendered HTML under caller-supplied keys and generation markers.
  class Cache
    WriteFailed = Class.new(StandardError)

    # @param store [ActiveSupport::Cache::Store] Shared by rendering and invalidating processes.
    # @param retention [ActiveSupport::Duration] Lifetime of each HTML entry.
    def initialize(store:, retention:, logger:, log_label:)
      @store = store
      @retention = retention
      @logger = logger
      @log_label = log_label
    end

    # Missing markers get fresh values so surviving HTML cannot become current again.
    # @param keys [Array<Array>] Generation keys in version order.
    # @return [Array<String>] Current generations.
    def generations(keys)
      values = @store.read_multi(*keys)
      keys.map do |key|
        values.fetch(key) { @store.fetch(key, expires_in: 2 * @retention) { SecureRandom.uuid } }
      end
    end

    # Capture before loading the records or refreshing authorization settings.
    # @yieldreturn [Object] Optional version component from the request's settings.
    # @return [Entry] A document entry, unavailable if the generation read failed.
    def capture(key:, generation_keys:, &version_context)
      Entry.new(
        store: @store, retention: @retention, logger: @logger, log_label: @log_label,
        key:, generations: read_generations(generation_keys), version_context:
      )
    end

    # @param keys [Array<Array>] Generation markers to replace or delete.
    # @raise [WriteFailed] If FileStore reports a failed write.
    def expire(keys)
      if @store.is_a?(ActiveSupport::Cache::FileStore)
        # FileStore deletion can report a missing file when storage is inaccessible.
        keys.each do |key|
          raise WriteFailed unless @store.write(key, SecureRandom.uuid, expires_in: 2 * @retention)
        end
      else
        @store.delete_multi(keys)
      end
    end

    private

    def read_generations(keys)
      generations(keys)
    rescue SystemCallError, IOError => error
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
