# frozen_string_literal: true

module DetailPages
  # Persists cache suspension in the database even when cached files remain readable.
  class Invalidation
    # @param failure_key [String] Settings key used to suspend this family of pages.
    def initialize(failure_key:, logger:, log_label:)
      @failure_key = failure_key
      @logger = logger
      @log_label = log_label
    end

    # @yield Resolve and expire affected generations after the data change commits.
    # @return [Boolean] Whether invalidation completed.
    def guard
      yield
      true
    rescue SystemCallError, IOError, Cache::WriteFailed, ActiveRecord::ActiveRecordError => error
      @logger.error("#{@log_label} invalidation failed: #{error.class}")
      now = Time.current
      Setting.insert_all!([{ key: @failure_key, value: '1', created_at: now, updated_at: now }])
      false
    end

    # Clear only failures observed before the purge so concurrent failures stay visible.
    # @yieldreturn [Boolean] Whether installation-wide expiration completed.
    # @return [Boolean] Whether expiration completed.
    def recover
      failures = Setting.where(key: @failure_key).ids
      expired = yield
      Setting.where(key: @failure_key, id: failures).delete_all if expired
      expired
    end
  end
end
