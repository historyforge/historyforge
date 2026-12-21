# frozen_string_literal: true

module CensusRecords
  # Lists canonical census record URLs for one indexable schedule.
  class Sitemap < ::Sitemap
    # @param access [CensusRecords::PublicAccess] public scope for an indexable schedule
    # @param url_options [Hash] request origin when a canonical origin is unavailable
    def initialize(access:, url_options:)
      @definition = access.definition
      scope = access.scope
      # Census tables use both 32-bit and 64-bit primary keys.
      id_bytes = scope.model.type_for_attribute('id').limit
      super(scope:, url_options:, shard_size: SHARD_SIZE, max_id: 2**(id_bytes * 8 - 1) - 1)
    end

    # @return [Array<String>] canonical shard URLs for occupied public ranges
    def shard_urls
      collect_shard_urls do |shard|
        routes.census_sitemap_url(shard:, **@definition.route_options, **url_options)
      end
    end

    # @param shard [Integer] zero-based ID range for the schedule
    # @return [Hash, nil] XML and its validator, or nil for an invalid or empty range
    def records(shard)
      range = shard_range(shard)
      return unless range

      rows = scope.where(id: range).order(:id).pluck(:id, :updated_at, :reviewed_at)
      return if rows.empty?

      # Read current membership before consulting the XML cache so bulk writes and
      # moderation changes are visible even when callbacks have been bypassed.
      fingerprint = Digest::SHA256.hexdigest(Marshal.dump(rows))
      cached_shard(shard, @definition.id, fingerprint) do
        urlset do |xml|
          rows.each do |id, updated_at, reviewed_at|
            xml.url do
              xml.loc routes.census_record_url(id:, **@definition.route_options, **url_options)
              date = [updated_at, reviewed_at].compact.max
              xml.lastmod date.utc.iso8601 if date
            end
          end
        end
      end
    end
  end
end
