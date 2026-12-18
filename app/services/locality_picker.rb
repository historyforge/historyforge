# frozen_string_literal: true

# Supplies the ordered locality choices for the shared application header.
module LocalityPicker
  CACHE_KEY = 'locality-picker'

  class << self
    # @return [Array<Array(Integer, String)>] Locality ID and label pairs in display order.
    def entries
      SiteLookupCache.fetch(CACHE_KEY) { load_entries }
    end

    def refresh
      SiteLookupCache.refresh(CACHE_KEY) { load_entries }
    end

    private

    def load_entries
      Locality.pluck(:id, :short_name)
    end
  end
end
