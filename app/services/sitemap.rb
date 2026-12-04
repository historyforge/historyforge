# frozen_string_literal: true

class Sitemap
  NAMESPACE = 'http://www.sitemaps.org/schemas/sitemap/0.9'
  SHARD_SIZE = 50_000
  MAX_ID = 2**31 - 1
  CACHE_TTL = 15.minutes

  def self.index(shard_urls)
    return if shard_urls.empty?

    build_xml(:sitemapindex) do |xml|
      shard_urls.each { |url| xml.sitemap { xml.loc url } }
    end
  end

  def initialize(scope:, url_options:, shard_size:, max_id:)
    @scope = scope
    @routes = Rails.application.routes.url_helpers
    @url_options = url_options.merge(People::PublicUrlOptions.call)
    @shard_size = shard_size
    @max_id = max_id
  end

  private

  attr_reader :scope, :routes, :url_options

  def collect_shard_urls
    cached('index') do
      urls = []
      next_id = scope.where(id: 1..@max_id).minimum(:id)
      while next_id
        shard = (next_id - 1) / @shard_size
        urls << yield(shard)
        upper_id = (shard + 1) * @shard_size
        break if upper_id >= @max_id

        next_id = scope.where(id: (upper_id + 1)..@max_id).minimum(:id)
      end
      urls.presence
    end || []
  end

  def shard_range(shard)
    return unless shard.between?(0, (@max_id - 1) / @shard_size)

    (shard * @shard_size + 1)..[(shard + 1) * @shard_size, @max_id].min
  end

  def cached(*parts, &block)
    database = scope.model.connection_db_config.configuration_hash.values_at(:host, :port, :database)
    key = ['sitemap-v2', scope.table_name, database, routes.sitemap_url(**url_options), @shard_size, *parts]
    Rails.cache.fetch(key, expires_in: CACHE_TTL, skip_nil: true, &block)
  end

  def urlset(&block)
    self.class.build_xml(:urlset, &block)
  end

  def self.build_xml(root)
    Nokogiri::XML::Builder.new(encoding: 'UTF-8') do |xml|
      xml.public_send(root, xmlns: NAMESPACE) { yield xml }
    end.to_xml
  end
end
