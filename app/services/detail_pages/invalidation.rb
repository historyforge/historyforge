# frozen_string_literal: true

module DetailPages
  # Reports an invalidation failure after the data has already committed.
  module Invalidation
    # @param log_label [String] The cache family to identify in the error log.
    # @yield Resolve and expire affected generations after the data change commits.
    # @return [Boolean] Whether invalidation completed.
    def self.guard(log_label:)
      yield
      true
    rescue SystemCallError, IOError, Cache::WriteFailed, ActiveRecord::ActiveRecordError => error
      Rails.logger.error("#{log_label} invalidation failed: #{error.class}: #{error.message}")
      false
    end
  end
end
