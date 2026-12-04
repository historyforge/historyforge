# frozen_string_literal: true

module Buildings
  class Sitemap < ::Sitemap
    def initialize(url_options:)
      super(scope: Building.reviewed, url_options:, shard_size: SHARD_SIZE, max_id: MAX_ID)
    end

    def shard_urls
      collect_shard_urls { |shard| routes.buildings_sitemap_url(shard:, **url_options) }
    end

    def buildings(shard)
      range = shard_range(shard)
      return unless range

      cached('buildings', shard) do
        ids = scope.where(id: range).order(:id).pluck(:id)
        next if ids.empty?

        urlset do |xml|
          ids.each { |id| xml.url { xml.loc routes.building_url(id, **url_options) } }
        end
      end
    end
  end
end
