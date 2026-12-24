# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Public Building sitemaps', type: :request do
  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://history.example:444')
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return(nil)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    host! 'alias.example'
    https!
  end

  it 'returns 404 for an empty index or shard and includes the first building once reviewed' do
    building = create(:building, id: 1)

    [sitemap_path, buildings_sitemap_path(shard: 0)].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end

    building.update!(reviewed_at: Time.current)
    get sitemap_path
    expect(response).to have_http_status(:ok)
    expect(index_locations).to eq([canonical(buildings_sitemap_path(shard: 0))])

    get buildings_sitemap_path(shard: 0)
    expect(shard_locations).to eq([canonical(building_path(building))])
  end

  it 'reuses the rendered index and both shards across FileStore readers' do
    create(:person, id: 1)
    create(:building, :reviewed, id: 1)
    Dir.mktmpdir do |directory|
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::FileStore.new(directory))
      documents = warm_sitemaps
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::FileStore.new(directory))
      host! 'second-alias.example'

      expect_warm_sitemaps(documents)
    end
  end

  def warm_sitemaps
    paths = [sitemap_path, buildings_sitemap_path(shard: 0), people_sitemap_path(shard: 0)]
    documents = paths.to_h do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control'].split(', ')).to contain_exactly('public', 'no-cache')
      expect(response.headers['ETag']).to be_present
      [path, [response.body, response.headers['ETag']]]
    end
    expect(documents.values.map(&:last).uniq.size).to eq(paths.size)
    documents
  end

  def expect_warm_sitemaps(documents)
    data_queries = []
    record_query = lambda do |event|
      sql = event.payload.fetch(:sql)
      data_queries << sql if sql.match?(/FROM "(?:people|buildings|census_\d+_records)"/)
    end
    ActiveSupport::Notifications.subscribed(record_query, 'sql.active_record') do
      documents.each do |path, (xml, etag)|
        get path
        expect(response.body).to eq(xml)
        expect(response.headers['ETag']).to eq(etag)

        get path, headers: { 'If-None-Match' => %("other", #{etag}) }
        expect(response).to have_http_status(:not_modified)
        expect(response.body).to be_empty
        expect(response.headers['ETag']).to eq(etag)
        expect(response.headers['Cache-Control'].split(', ')).to contain_exactly('public', 'no-cache')

        get path, headers: { 'If-None-Match' => '"other"' }
        expect(response).to have_http_status(:ok)
        expect(response.body).to eq(xml)
      end
    end
    expect(data_queries).to be_empty
  end

  it 'indexes only occupied reviewed ID ranges and emits each canonical building URL once' do
    last_in_first_shard = create(:building, :reviewed, id: 50_000)
    last_in_second_shard = create(:building, :reviewed, id: 100_000)
    first_in_second_shard = create(:building, :reviewed, id: 50_001)
    create(:building, id: 50_002)
    create(:building, id: 100_001)
    last_building = create(:building, :reviewed, id: 2_147_483_647)

    get sitemap_path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/xml')
    expect(index_locations).to eq([0, 1, 42_949].map { |shard| canonical(buildings_sitemap_path(shard:)) })

    {
      0 => [last_in_first_shard],
      1 => [first_in_second_shard, last_in_second_shard],
      42_949 => [last_building],
    }.each do |shard, buildings|
      get buildings_sitemap_path(shard:)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('application/xml')
      expect(shard_locations).to eq(buildings.map { |building| canonical(building_path(building)) })
      expect(xml_values('/s:urlset/s:url/s:lastmod')).to be_empty
    end

    [2, 3, 42_950].each do |shard|
      get buildings_sitemap_path(shard:)
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'lists both resource types with reviewed buildings' do
    person = create(:person, id: 1)
    building = create(:building, :reviewed, id: 1)
    people_shard = people_sitemap_path(shard: 0)
    building_shard = buildings_sitemap_path(shard: 0)

    get sitemap_path
    shards = index_locations
    expect(shards).to contain_exactly(canonical(people_shard), canonical(building_shard))
    expected = { people_shard => person_path(person), building_shard => building_path(building) }
    shards.each do |shard_url|
      get shard_url
      expect(response).to have_http_status(:ok)
      record_url = shard_locations.sole
      expect(record_url).to eq(canonical(expected.fetch(URI.parse(shard_url).path)))

      get record_url
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css('link[rel="canonical"]')['href']).to eq(record_url)
    end
  end

  it 'separates cached indexes and shards by request origin without BASE_URL' do
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(nil)
    building = create(:building, :reviewed, id: 1)
    shard = buildings_sitemap_path(shard: 0)

    %w[first.example second.example].each do |host|
      host! host
      get sitemap_path
      expect(index_locations).to eq(["https://#{host}#{shard}"])
      get shard
      expect(shard_locations).to eq(["https://#{host}#{building_path(building)}"])
    end
  end

  it 'honors the global indexing flag after warming both resource caches' do
    create(:person, id: 1)
    create(:building, :reviewed, id: 1)
    paths = [sitemap_path, buildings_sitemap_path(shard: 0), people_sitemap_path(shard: 0)]
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
    end

    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return('true')
    paths.each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  def canonical(path)
    "https://history.example:444#{path}"
  end

  def index_locations
    xml_values('/s:sitemapindex/s:sitemap/s:loc')
  end

  def shard_locations
    xml_values('/s:urlset/s:url/s:loc')
  end

  def xml_values(path)
    Nokogiri::XML(response.body) { |config| config.strict }.xpath(path, 's' => Sitemap::NAMESPACE).map(&:text)
  end
end
