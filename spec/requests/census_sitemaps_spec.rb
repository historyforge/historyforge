# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Public Census sitemaps', type: :request do
  include CensusPublicationSettings
  include CensusRegistryFixture
  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://history.example:444')
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return(nil)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    host! 'alias.example'
    https!
  end

  it 'lists only occupied public ranges and emits canonical reviewed URLs with modification dates' do
    set_census_publication(1910, public: true)
    set_census_publication(1940, public: false, private: true)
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
    set_census_publication(1910, public: true)
    register_state_census
    federal = create(:census1910_record, id: 1, reviewed_at: Time.current)
    state = create(:census1940_record, id: 1, reviewed_at: Time.current)

    get sitemap_path
    expect(census_locations).to contain_exactly(
      canonical(shard_path(0)), canonical(shard_path(0, jurisdiction: 'us-ny'))
    )

    { 'us' => federal, 'us-ny' => state }.each do |jurisdiction, record|
      get canonical(shard_path(0, jurisdiction:))
      expect(response).to have_http_status(:ok)
      loc = xml_values('/s:urlset/s:url/s:loc').sole
      expect(loc).to eq(canonical("/census/#{jurisdiction}/1910/1"))

      get loc
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css('link[rel="canonical"]')['href']).to eq(loc)
      expect(response.parsed_body.at_css('h1').text).to eq(CensusRecords::DisplayFields.new(record).name)
    end
  end

  it 'revalidates a cached shard in one bounded record query and removes newly unreviewed rows' do
    set_census_publication(1910, public: true)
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

  it 'rechecks global indexing after caching the index and shard' do
    set_census_publication(1910, public: true)
    create(:census1910_record, id: 1, reviewed_at: Time.current)
    paths = [sitemap_path, shard_path(0)]
    etags = paths.to_h do |path|
      get path
      expect(response).to have_http_status(:ok)
      [path, response.headers.fetch('ETag')]
    end

    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return('true')
    etags.each do |path, etag|
      get path, headers: { 'If-None-Match' => etag }
      expect(response).to have_http_status(:not_found)
      expect(response.headers['Cache-Control']).to eq('no-store')
    end
  end

  context 'after a committed publication setting change' do
    include Devise::Test::IntegrationHelpers
    include ActiveSupport::Testing::TimeHelpers
    self.use_transactional_tests = false

    it 'revalidates the FileStore index and shards after an administrator withdraws a schedule' do
      setting = Setting.find_by!(key: 'enabled_public_1910')
      original_value = setting.value
      Dir.mktmpdir do |directory|
        sitemap_cache = File.join(directory, 'sitemaps')
        allow(ENV).to receive(:[]).with('HF_SITE_LOOKUP_CACHE_DIR').and_return(File.join(directory, 'lookups'))
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::FileStore.new(sitemap_cache))
        setting.update!(value: '1')
        locality = create(:locality)
        person = travel_to(Time.utc(2020)) { create(:person) }
        row = travel_to(Time.utc(2021)) { create(:census1910_record, locality:, person:) }
        travel_to(Time.utc(2022)) { row.update!(reviewed_at: Time.current) }
        person_updated_at = person.reload.updated_at.utc.iso8601
        administrator = create(:administrator)
        guest = open_session
        census_shard = shard_path((row.id - 1) / Sitemap::SHARD_SIZE)
        person_shard = people_sitemap_path(shard: (person.id - 1) / People::Sitemap::SHARD_SIZE)
        etags = [sitemap_path, census_shard, person_shard].to_h do |path|
          guest.get path
          expect(guest.response).to have_http_status(:ok)
          [path, guest.response.headers.fetch('ETag')]
        end
        expect(person_lastmod(guest.response.body, person)).to eq('2022-01-01T00:00:00Z')

        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::FileStore.new(sitemap_cache))
        sign_in administrator
        settings_url = settings_path(group_id: setting.group.id)
        post settings_url, params: { settings: { setting.id.to_s => { value: '0' } } }
        expect(response).to redirect_to(settings_url)
        expect(setting.reload.value).to eq('0')

        guest.get sitemap_path, headers: { 'If-None-Match' => etags.fetch(sitemap_path) }
        expect(guest.response).to have_http_status(:ok)
        expect(guest.response.body).not_to include(canonical(census_shard))
        expect(guest.response.body).to include(canonical(person_shard))

        guest.head census_shard, headers: { 'If-None-Match' => etags.fetch(census_shard) }
        expect(guest.response).to have_http_status(:not_found)
        expect(guest.response.headers['Cache-Control']).to eq('no-store')

        guest.get person_shard, headers: { 'If-None-Match' => etags.fetch(person_shard) }
        expect(guest.response).to have_http_status(:ok)
        expect(person_lastmod(guest.response.body, person)).to eq(person_updated_at)
      ensure
        setting.update!(value: original_value)
        [row, person, locality, administrator].compact.each do |record|
          AuditLog.where(loggable: record).delete_all
          record.destroy!
        end
        Current.reset
      end
    end

    def person_lastmod(xml, person)
      namespace = { 's' => Sitemap::NAMESPACE }
      rows = Nokogiri::XML(xml) { |config| config.strict }.xpath('/s:urlset/s:url', namespace)
      row = rows.find { |entry| entry.at_xpath('s:loc', namespace).text == canonical(person_path(person)) }
      row.at_xpath('s:lastmod', namespace).text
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
