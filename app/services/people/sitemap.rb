# frozen_string_literal: true

module People
  # Lists canonical Person pages and derives lastmod from public data.
  class Sitemap < ::Sitemap
    SHARD_SIZE = ::Sitemap::SHARD_SIZE
    MAX_PERSON_ID = MAX_ID

    def initialize(url_options:)
      super(scope: Person.all, url_options:, shard_size: SHARD_SIZE, max_id: MAX_PERSON_ID)
    end

    def shard_urls
      collect_shard_urls { |shard| routes.people_sitemap_url(shard:, **url_options) }
    end

    # @return [Hash, nil] cached Person shard document, or nil for an invalid or empty range
    def people(shard)
      range = shard_range(shard)
      return unless range

      years = CensusYears.visible_to_user(nil)
      cached_shard(shard, years) do
        people = scope.where(id: range).order(:id).pluck(:id, :updated_at)
        next if people.empty?

        last_modified = census_last_modified(range, years)
        urlset do |xml|
          people.each do |id, updated_at|
            xml.url do
              xml.loc routes.person_url(id, **url_options)
              date = [updated_at, last_modified[id]].compact.max
              xml.lastmod date.utc.iso8601 if date
            end
          end
        end
      end
    end

    private

    # @param years [Array<Integer>] years visible to anonymous visitors
    # @return [Hash{Integer => Time}] latest public census update or review time by Person ID
    def census_last_modified(range, years)
      public_ability = Ability.new(nil)
      years.each_with_object({}) do |year, dates|
        CensusRecord.for_year(year).accessible_by(public_ability, :read).where(person_id: range).group(:person_id)
                    .maximum(Arel.sql('GREATEST(updated_at, reviewed_at)')).each do |id, date|
          dates[id] = [dates[id], date].compact.max
        end
      end
    end
  end
end
