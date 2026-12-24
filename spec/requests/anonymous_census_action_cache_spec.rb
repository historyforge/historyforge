# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Anonymous Census detail action cache', type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:record) do
    create(:census1910_record, reviewed_at: Time.current, first_name: 'Mabel', middle_name: nil, last_name: 'Brown')
  end
  let(:path) { census_record_path(year: 1910, id: record.id) }

  around do |example|
    cache_flag = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    example.run
  ensure
    ENV['HF_ACTION_CACHE'] = cache_flag
  end

  before do
    allow(Rails).to receive(:cache).and_return(store)
  end

  def cache_status
    response.headers['X-HistoryForge-Detail-Cache']
  end

  it 'refreshes both sides of a Census correction on warm People and Building pages' do
    old_person, new_person = create_list(:person, 2)
    old_building, new_building = create_list(:building, 2, :reviewed, locality: record.locality)
    record.update!(person: old_person, building: old_building)
    old_pages = [person_path(old_person), building_path(old_building)]
    new_pages = [person_path(new_person), building_path(new_building)]
    [path, *old_pages, *new_pages].each { |url| get url }
    expect(links_on(path, 'HIT')).to include(*old_pages)
    old_pages.each { |url| expect(links_on(url, 'HIT')).to include(path) }
    new_pages.each { |url| expect(links_on(url, 'HIT')).not_to include(path) }

    record.update!(person: new_person, building: new_building)

    expect(links_on(path, 'MISS')).to include(*new_pages)
    old_pages.each { |url| expect(links_on(url, 'MISS')).not_to include(path) }
    new_pages.each { |url| expect(links_on(url, 'MISS')).to include(path) }
  end

  def links_on(url, expected_status)
    get url
    expect(cache_status).to eq(expected_status), url
    document.css('a[href]').map { |a| a['href'] }
  end

  def document
    Nokogiri::HTML(response.body)
  end

  def historical_work
    events = Hash.new { |results, name| results[name] = [] }
    subscriber = ->(event) { events[event.name] << event.payload }
    names = /\A(?:sql\.active_record|render_(?:template|layout)\.action_view|instantiation\.active_record)\z/
    ActiveSupport::Notifications.subscribed(subscriber, names) { yield }
    events
  end

  it 'renders the same public page with the cache disabled' do
    navigation = { results: '1', s: { last_name_eq: 'Brown' } }
    get path, params: { navigation: }
    expect(cache_status).to eq('MISS')
    public_html = response.body

    ENV.delete('HF_ACTION_CACHE')
    get path, params: { navigation: }

    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.body).to eq(public_html)
  end

  it 'reads an entry stored using the canonical record and its generation keys' do
    base_url = ENV['BASE_URL']
    ENV['BASE_URL'] = 'https://publication.example'
    namespace = ['census-public-detail', ENV['BASE_URL']]
    record_path = path
    generations = %w[installation-generation year-generation schedule-generation record-generation]
    scopes = [['all'], [1910], ['schedule', record.census_definition.id], [record_path]]
    scopes.zip(generations).each do |scope, value|
      store.write([*namespace, 'generation', *scope], value)
    end
    context = ['http://www.example.com', '', I18n.locale, *ENV.values_at('BASE_URL', 'APP_NAME', 'CENSUS_DATA_LICENSE_URL')]
    key = [*namespace, record_path, 'html', CensusRecords::DetailPageCache::HTML_CACHE_VERSION, context]
    people_public = Setting.find_by!(key: 'people_public').cast_value == true
    html = '<html><body>Previously cached Census document</body></html>'
    store.write(key, html, version: [*generations, people_public].join('/'))

    get record_path

    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(html)
  ensure
    ENV['BASE_URL'] = base_url
  end

  it 'reuses the full canonical HTML across navigation queries without historical work or session writes' do
    allow(CensusRecords::BuildDetailPage).to receive(:call).and_call_original
    allow(CensusRecords::ShowViewModel).to receive(:new).and_call_original
    allow(CensusRecords::LoadDetailEvidence).to receive(:call).and_call_original
    other_locality = create(:locality)
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(true)

    miss_events = historical_work { get path }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    expect(miss_events['render_layout.action_view']).not_to be_empty
    expect(document.at_css('h1').text).to eq('Brown, Mabel')
    expect(URI.parse(document.at_css('link[rel="canonical"]')['href']).request_uri).to eq(path)
    expect(document.at_css('meta[name^="csrf-"], input[name="authenticity_token"]')).to be_nil
    expect(response.headers['Set-Cookie']).to be_nil
    nav = document.at_css('nav[aria-label="Record navigation"][data-record-navigation]')
    year = 1910
    id = record.id
    expect(nav.css('a').map { |link| [link.text.strip, link['href']] }).to eq([
      ['Previous', previous_census_record_path(year:, id:)],
      ['Return to search', return_to_search_census_record_path(year:, id:)],
      ['Next', next_census_record_path(year:, id:)]
    ])
    fresh = response.body

    put set_locality_path(other_locality)
    navigation = { results: '1', s: { last_name_eq: 'Brown' } }
    events = historical_work do
      get path, params: { navigation: }, headers: { 'Accept' => '*/*' }
    end

    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(fresh)
    expect(response.headers['Set-Cookie']).to be_nil
    record_loads = events['instantiation.active_record'].pluck(:class_name)
    templates = events['render_template.action_view'].pluck(:identifier)
    layouts = events['render_layout.action_view']
    sql = events['sql.active_record'].pluck(:sql)
    expect(record_loads).not_to include(a_string_matching(/\ACensus\d+Record\z/))
    expect(layouts).to be_empty
    expect(templates).not_to include(a_string_matching(%r{/census_records/main/show\.html\.slim\z}))
    census_queries = sql.grep(/\bFROM "census_1910_records"/i)
    expect(census_queries.size).to eq(1)
    expect(census_queries.first).not_to match(/\b(?:family_id|dwelling_number|enum_dist)\b|"census_1910_records"\.\*/i)

    picker_path = picker_localities_path(return_to: path)
    headers = { 'Turbo-Frame' => 'header-locality-picker' }
    open_session do |other_visitor|
      other_visitor.put set_locality_path(record.locality)
      other_visitor.get path
      expect(other_visitor.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
      expect(other_visitor.response.body).to eq(fresh)

      other_visitor.get picker_path, headers: headers
      picker = Nokogiri::HTML(other_visitor.response.body).at_css('turbo-frame#header-locality-picker')
      expect(picker.at_css('[aria-current=true]').text.strip).to eq("#{record.locality.short_name} (current)")
    end

    get picker_path, headers: headers
    expect(document.at_css('turbo-frame#header-locality-picker [aria-current=true]').text.strip)
      .to eq("#{other_locality.short_name} (current)")

    expect(CensusRecords::BuildDetailPage).to have_received(:call).once
    expect(CensusRecords::ShowViewModel).to have_received(:new).once
    expect(CensusRecords::LoadDetailEvidence).to have_received(:call).once
  end

  it 'keeps default navigation in the cached document without writing a notice' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body
    href = document.at_css('nav[aria-label="Record navigation"] a[rel~="next"]')['href']

    get href
    expect(response).to redirect_to(path)
    expect(response.headers['Set-Cookie']).to be_nil
    follow_redirect!
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'refreshes the menu after a shared layout setting invalidates the cached page' do
    visibility = Setting.find_by!(key: 'enabled_public_1920')
    visibility.update!(value: '1')

    get path
    expect(cache_status).to eq('MISS')
    expect(document.at_css("#main-header a[href='#{census_records_path(year: 1920)}']")).to be_present

    visibility.update!(value: '0')
    # The settings and page invalidation callbacks run after the outer transaction commits.
    store.delete(Setting::CACHE_KEY)
    CensusRecords::DetailPageCache.expire_all
    get path

    expect(cache_status).to eq('MISS')
    expect(document.at_css('h1').text).to eq('Brown, Mabel')
    expect(document.at_css("#main-header a[href='#{census_records_path(year: 1920)}']")).to be_nil
  end

  it 'bypasses the cached page for an authenticated visitor' do
    get path
    expect(cache_status).to eq('MISS')

    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(document.at_css('.census-record-actions a:has(.fa-pencil)')).to be_present
    expect(document.at_css('nav[aria-label="Record navigation"]')).to be_present
  end

  it 'keeps the shared picker and Forge embed outside the Census detail cache' do
    get path
    expect(cache_status).to eq('MISS')

    get picker_localities_path(return_to: path), headers: { 'Turbo-Frame' => 'header-locality-picker' }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil

    get forge_census_record_path(jurisdiction: 'us', year: 1910, id: record.id)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.headers['Cache-Control']).to include('no-store')
  end

  it 'uses a warm Census cache entry for HEAD and still checks review access' do
    get path
    expect(cache_status).to eq('MISS')
    expect(CensusRecords::BuildDetailPage).not_to receive(:call)

    head path
    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
    expect(cache_status).to eq('HIT')

    record.update_columns(reviewed_at: nil)
    head path
    expect(response).to redirect_to(root_path)
    expect(response.body).to be_empty
  end

  it 'returns an empty 406 without looking up the record or consulting its warm cache' do
    get path, headers: { 'Accept' => '*/*' }
    expect(cache_status).to eq('MISS')
    public_html = response.body
    allow(Census1910Record).to receive(:find).and_call_original
    allow(CensusRecords::DetailPageCache).to receive(:capture).and_call_original

    get "#{path}.json", headers: { 'Accept' => 'text/html' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil

    get path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil
    expect(Census1910Record).not_to have_received(:find)
    expect(CensusRecords::DetailPageCache).not_to have_received(:capture)

    get path, headers: { 'Accept' => 'application/json, text/html;q=0.8' }
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'sets the installation robots header on both cache misses and hits' do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return('true')

    %w[MISS HIT].each do |status|
      get path
      expect(cache_status).to eq(status)
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    end
  end

  it 'omits a guest notice from public HTML with caching on or off' do
    [['1', 'MISS'], ['1', 'HIT'], ['0', nil]].each do |flag, status|
      ENV['HF_ACTION_CACHE'] = flag
      flash = ActionDispatch::Flash::FlashHash.new
      flash.now[:notice] = 'A message for this visitor.'
      get path, env: { ActionDispatch::Flash::KEY => flash }

      expect(cache_status).to eq(status)
      expect(response.body).not_to include('A message for this visitor.')
    end
  end

  it 'shares the same cached document across slugged, explicit HTML, and canonical routes' do
    get slugged_census_record_path(jurisdiction: 'us', year: 1910, id: record.id, slug: 'mabel-brown')
    expect(cache_status).to eq('MISS')
    public_html = response.body
    expect(URI.parse(document.at_css('link[rel="canonical"]')['href']).path).to eq(path)

    [path, "#{path}.html"].each do |alias_path|
      get alias_path
      expect(cache_status).to eq('HIT')
      expect(response.body).to eq(public_html)
    end
  end

  it 'shares the full document across unused query parameters' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get path, params: { utm_source: 'grid' }
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'only accesses the cache after a legacy browser request reaches the canonical path' do
    get "/census/1910/#{record.id}"
    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to(path)
    expect(cache_status).to be_nil

    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')

    get path
    expect(cache_status).to eq('HIT')
  end

  it 'rechecks record review before using a cached page' do
    get path
    expect(cache_status).to eq('MISS')

    # Bypass the invalidation callback to exercise authorization on an existing entry.
    record.update_columns(reviewed_at: nil)
    get path

    expect(response).to redirect_to(root_path)
    expect(response.body).not_to include('Brown, Mabel')
  end

  it 'does not serve a previously cached page for a deleted record' do
    get path
    expect(cache_status).to eq('MISS')
    record.destroy!

    expect { get path }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'rechecks public year access before using a cached page' do
    get path
    expect(cache_status).to eq('MISS')

    # Bypass the page invalidation callback while refreshing the settings snapshot.
    Setting.find_by!(key: 'enabled_public_1910').update_columns(value: '0')
    store.delete(Setting::CACHE_KEY)
    get path

    expect(response).to redirect_to(root_path)
    expect(response.body).not_to include('Brown, Mabel')
  end

  it 'uses a separate entry after the Census HTML cache version changes' do
    get path
    expect(cache_status).to eq('MISS')

    cache = CensusRecords::DetailPageCache
    stub_const("#{cache}::HTML_CACHE_VERSION", cache::HTML_CACHE_VERSION + 1)
    get path
    expect(cache_status).to eq('MISS')

    get path
    expect(cache_status).to eq('HIT')
  end

  it 'reuses cached HTML for a week' do
    cached_at = Time.current.change(usec: 0)

    travel_to cached_at do
      get path
      expect(cache_status).to eq('MISS')
    end

    travel_to cached_at + 6.days do
      get path
      expect(cache_status).to eq('HIT')
    end

    travel_to cached_at + 1.week do
      get path
      expect(cache_status).to eq('MISS')
    end
  end

  it 'rebuilds the page after manual record, schedule, year, or installation expiration' do
    cache = CensusRecords::DetailPageCache
    get path
    expect(cache_status).to eq('MISS')

    [
      -> { cache.expire_record(definition: record.census_definition, id: record.id) },
      -> { cache.expire_schedule(definition: record.census_definition) },
      -> { cache.expire_year(year: 1910) },
      -> { cache.expire_all }
    ].each do |expire|
      get path
      expect(cache_status).to eq('HIT')

      expire.call
      get path
      expect(cache_status).to eq('MISS')
    end
  end

  it 'serves the historical document when reading generation markers fails' do
    key_arguments = CensusRecords::DetailPageCache.generation_keys(definition: record.census_definition, id: record.id)
    allow(store).to receive(:read_multi).and_call_original
    allow(store).to receive(:read_multi).with(*key_arguments).and_raise(IOError, 'Cache unavailable')

    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('ERROR')
    expect(document.at_css('h1').text).to eq('Brown, Mabel')
  end

  it 'keeps serving warm HTML after failed invalidation until its generation expires' do
    cache = CensusRecords::DetailPageCache
    get path
    expect(cache_status).to eq('MISS')
    original_html = response.body
    record_key = cache.generation_keys(definition: record.census_definition, id: record.id).last
    allow(store).to receive(:delete_multi).and_call_original
    allow(store).to receive(:delete_multi).with([record_key]).and_raise(IOError, 'Cache unavailable')

    record.update!(notes: 'A freshly corrected transcription')
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(original_html)

    expect(cache.expire_year(year: 1910)).to be(true)
    get path

    expect(cache_status).to eq('MISS')
    expect(response.body).to include('A freshly corrected transcription')
  end

  it 'returns rendered HTML if storing the response raises an error' do
    allow(store).to receive(:write).and_wrap_original do |write, key, *args, **options|
      raise Errno::ENOSPC if Array(key).include?('html')

      write.call(key, *args, **options)
    end

    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('ERROR')
    expect(document.at_css('h1').text).to eq('Brown, Mabel')
  end
end
