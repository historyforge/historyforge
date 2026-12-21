# frozen_string_literal: true

# Discovers occupied ID ranges and caches the XML representation of public sitemaps.
class Sitemap
  NAMESPACE = 'http://www.sitemaps.org/schemas/sitemap/0.9'
  SHARD_SIZE = 50_000
  MAX_ID = 2**31 - 1
  CACHE_TTL = 24.hours
  RACE_CONDITION_TTL = 10.seconds

  # Keys the cached index by the currently indexable schedules so access changes
  # take effect on the next request.
  # @param url_options [Hash] request URL options, overridden by the configured canonical origin
  # @param people_public [Boolean, nil] whether the current settings allow anonymous Person access
  # @return [Hash, nil] cached index document, or nil when there are no public shards
  def self.index(url_options:, people_public:)
    options = url_options.merge(People::PublicUrlOptions.call)
    census_access = CensusRegistry.all.map { |definition| CensusRecords::PublicAccess.new(definition) }.select(&:indexable?)
    census_ids = census_access.map { |access| access.definition.id }
    cached_document(ApplicationRecord, options, 'index', SHARD_SIZE, People::Sitemap::SHARD_SIZE, !!people_public, census_ids) do
      shard_urls = Buildings::Sitemap.new(url_options:).shard_urls
      shard_urls += People::Sitemap.new(url_options:).shard_urls if people_public
      census_access.each { |access| shard_urls.concat(CensusRecords::Sitemap.new(access:, url_options:).shard_urls) }
      next if shard_urls.empty?

      build_xml(:sitemapindex) do |xml|
        shard_urls.each { |url| xml.sitemap { xml.loc url } }
      end
    end
  end

  # @yieldreturn [String, nil] XML for this cache key, or nil for an absent document
  # @return [Hash, nil] XML and its content validator, generated and cached together
  def self.cached_document(model, url_options, *parts)
    database = model.connection_db_config.configuration_hash.values_at(:adapter, :host, :port, :database, :username)
    canonical_url = Rails.application.routes.url_helpers.sitemap_url(**url_options)
    key = ['sitemap-v3', database.to_json, canonical_url, *parts]
    Rails.cache.fetch(key, expires_in: CACHE_TTL, race_condition_ttl: RACE_CONDITION_TTL, skip_nil: true) do
      xml = yield
      { xml:, etag: Digest::SHA256.hexdigest(xml) } if xml
    end
  end

  # @param scope [ActiveRecord::Relation] records eligible for both the index and shards
  # @param url_options [Hash] request URL options, overridden by the configured canonical origin
  def initialize(scope:, url_options:, shard_size:, max_id:)
    @scope = scope
    @routes = Rails.application.routes.url_helpers
    @url_options = url_options.merge(People::PublicUrlOptions.call)
    @shard_size = shard_size
    @max_id = max_id
  end

  def self.build_xml(root)
    Nokogiri::XML::Builder.new(encoding: 'UTF-8') do |xml|
      xml.public_send(root, xmlns: NAMESPACE) { yield xml }
    end.to_xml
  end

  private

  attr_reader :scope, :routes, :url_options

  # Seeks directly to the first eligible ID beyond each occupied range.
  # @yieldparam shard [Integer] zero-based number of an occupied shard
  # @return [Array<String>] canonical URLs for occupied shards in ID order
  def collect_shard_urls
    urls = []
    next_id = scope.where(id: 1..@max_id).minimum(:id)
    while next_id
      shard = (next_id - 1) / @shard_size
      urls << yield(shard)
      upper_id = (shard + 1) * @shard_size
      break if upper_id >= @max_id

      next_id = scope.where(id: (upper_id + 1)..@max_id).minimum(:id)
    end
    urls
  end

  def shard_range(shard)
    return unless shard.between?(0, (@max_id - 1) / @shard_size)

    (shard * @shard_size + 1)..[(shard + 1) * @shard_size, @max_id].min
  end

  def cached_shard(shard, *variants, &block)
    parts = ['shard', scope.table_name, @shard_size, shard, *variants]
    self.class.cached_document(scope.model, url_options, *parts, &block)
  end

  def urlset(&block)
    self.class.build_xml(:urlset, &block)
  end
end
