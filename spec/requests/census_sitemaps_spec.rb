# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Census sitemaps', type: :request do
  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://history.example:444')
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return(nil)
    allow(Setting).to receive(:can_view_public?).and_return(false)
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    host! 'alias.example'
    https!
  end

  it 'lists only occupied public ranges and emits canonical reviewed URLs with modification dates' do
    create(:census1910_record, id: 50_000, reviewed_at: Time.current)
    reviewed_at = Time.utc(2025, 12, 11, 9)
    record = create(:census1910_record, id: 50_001, reviewed_at:)
    record.update_columns(updated_at: reviewed_at - 1.day)
    create(:census1910_record, id: 50_002)
    create(:census1910_record, id: 100_001)
    create(:census1910_record, id: 2_147_483_647, reviewed_at: Time.current)
    create(:census1940_record, id: 1, reviewed_at: Time.current)

    get sitemap_path
    expect(response).to have_http_status(:ok)
    expect(census_locations).to eq(
      [0, 1, 42_949].map { |shard| canonical(shard_path(shard)) }
    )

    get shard_path(1)
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/xml')
    expect(xml_values('/s:urlset/s:url/s:loc')).to eq([canonical('/census/us/1910/50001')])
    expect(xml_values('/s:urlset/s:url/s:lastmod')).to eq([reviewed_at.iso8601])

    [shard_path(2), shard_path(42_950), shard_path(0, year: 1940), shard_path(0, year: 1911)].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'separates shards for schedules sharing a year and row ID' do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    state = CensusRegistry.for_jurisdiction('us', 1940).with(id: 'us_ny_test_1910', jurisdiction: 'us-ny', year: 1910)
    registry = CensusRegistry.new([federal, state])
    allow(CensusRegistry).to receive(:all).and_return(registry.all)
    allow(CensusRegistry).to receive(:for_jurisdiction) { |jurisdiction, year| registry.for_jurisdiction(jurisdiction, year) }
    create(:census1910_record, id: 1, reviewed_at: Time.current)
    create(:census1940_record, id: 1, reviewed_at: Time.current)

    get sitemap_path
    expect(census_locations).to contain_exactly(
      canonical(shard_path(0)), canonical(shard_path(0, jurisdiction: 'us-ny'))
    )

    %w[us us-ny].each do |jurisdiction|
      get shard_path(0, jurisdiction:)
      expect(response).to have_http_status(:ok)
      expect(xml_values('/s:urlset/s:url/s:loc')).to eq([canonical("/census/#{jurisdiction}/1910/1")])
    end
  end

  it 'revalidates a cached shard in one bounded record query and removes newly unreviewed rows' do
    first = create(:census1910_record, id: 1, reviewed_at: Time.current)
    second = create(:census1910_record, id: 2, reviewed_at: Time.current)
    path = shard_path(0)
    get path
    etag = response.headers.fetch('ETag')

    queries = []
    capture = ->(event) { queries << event.payload[:sql] if event.payload[:sql].include?('FROM "census_1910_records"') }
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      get path, headers: { 'If-None-Match' => etag }
    end
    expect(response).to have_http_status(:not_modified)
    expect(queries.size).to eq(1)
    expect(queries.first).to include('"census_1910_records"."id" BETWEEN')

    first.update_columns(reviewed_at: nil)
    get path, headers: { 'If-None-Match' => etag }
    expect(response).to have_http_status(:ok)
    expect(xml_values('/s:urlset/s:url/s:loc')).to eq([canonical('/census/us/1910/2')])

    second.update_columns(reviewed_at: nil)
    get path
    expect(response).to have_http_status(:not_found)
    expect(response.headers['Cache-Control']).to eq('no-store')
  end

  it 'rechecks global and schedule visibility after caching the index and shard' do
    person = create(:person)
    create(:census1910_record, id: 1, person:, reviewed_at: Time.current)
    paths = [sitemap_path, shard_path(0)]
    etags = paths.to_h do |path|
      get path
      expect(response).to have_http_status(:ok)
      [path, response.headers.fetch('ETag')]
    end

    allow(Setting).to receive(:can_view_public?).with(1910).and_return(false)
    get sitemap_path, headers: { 'If-None-Match' => etags.fetch(sitemap_path) }
    expect(response).to have_http_status(:ok)
    expect(census_locations).to be_empty
    person_shard = (person.id - 1) / People::Sitemap::SHARD_SIZE
    expect(xml_values('/s:sitemapindex/s:sitemap/s:loc')).to include(canonical(people_sitemap_path(shard: person_shard)))
    get shard_path(0), headers: { 'If-None-Match' => etags.fetch(shard_path(0)) }
    expect(response).to have_http_status(:not_found)

    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return('true')
    etags.each do |path, etag|
      get path, headers: { 'If-None-Match' => etag }
      expect(response).to have_http_status(:not_found)
    end
  end

  def shard_path(shard, jurisdiction: 'us', year: 1910)
    census_sitemap_path(shard:, jurisdiction:, year:)
  end

  def canonical(path)
    "https://history.example:444#{path}"
  end

  def census_locations
    xml_values('/s:sitemapindex/s:sitemap/s:loc').grep(%r{/sitemap-census-})
  end

  def xml_values(path)
    Nokogiri::XML(response.body) { |config| config.strict }.xpath(path, 's' => Sitemap::NAMESPACE).map(&:text)
  end
end
