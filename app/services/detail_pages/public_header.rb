# frozen_string_literal: true

require 'concurrent/atomic/atomic_reference'

module DetailPages
  # Keep one anonymous header per process, even when hosts or mount paths vary.
  # Publish the key and HTML together. Concurrent misses can render independently.
  module PublicHeader
    ENTRY = Concurrent::AtomicReference.new
    private_constant :ENTRY

    # The public picker renders only when multiple localities exist. Their
    # names and the selected locality come from a separate private request.
    # @yield The header rendered with the same navigation inputs as the key.
    # @return [ActiveSupport::SafeBuffer] Shared markup for public detail pages.
    def self.fetch(request:, localities:, years:, document_title:)
      return yield if Rails.application.config.enable_reloading

      key = [request.base_url, request.script_name, I18n.locale, LayoutAssets.version,
             localities.length > 1, years, document_title]
      entry = ENTRY.get
      return entry.last if entry && entry.first == key

      html = yield.freeze
      ENTRY.set([key, html].freeze)
      html
    end
  end
end
