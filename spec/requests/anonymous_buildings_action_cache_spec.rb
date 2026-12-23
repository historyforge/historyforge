# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Anonymous Building detail action cache', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:building) { create(:building, :reviewed, name: 'The Archive Building') }
  let(:path) { building_path(building) }

  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    example.run
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  before do
    allow(Rails).to receive(:cache).and_return(store)
  end

  def cache_status
    response.headers['X-HistoryForge-Buildings-Cache']
  end

  it 'shares the full document across the canonical and explicit HTML route' do
    allow(Buildings::BuildDetailPage).to receive(:call).and_call_original

    get path
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    expect(response.body).to include(building.name)
    expect(response.headers['Set-Cookie']).to be_nil
    html = response.body

    get building_path(building, format: :html)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(html)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.headers['Set-Cookie']).to be_nil
    expect(Buildings::BuildDetailPage).to have_received(:call).once
  end

  it 'reuses warm Building HTML for HEAD without caching a cold HEAD response' do
    head path
    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
    expect(cache_status).to eq('BYPASS')

    get path
    expect(cache_status).to eq('MISS')
    expect(Buildings::BuildDetailPage).not_to receive(:call)

    head path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(response.body).to be_empty
    expect(cache_status).to eq('HIT')
  end

  it 'uses the same record and cache key for a zero-padded decimal ID' do
    record = create(:building, :reviewed, id: 80_018)
    get building_path("0#{record.id}")
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).at_css('h1').text).to eq(record.name)
    public_html = response.body

    get building_path(record)
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'separates the interactive browser map from the crawler links' do
    create(:building, :reviewed, locality: building.locality, lat: building.lat + 0.0001)
    crawler = { 'User-Agent' => 'Googlebot' }

    get path
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).at_css('#miniforge')).to be_present

    get path, headers: crawler
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).at_css('#building-list')).to be_present

    get path, headers: crawler
    expect(cache_status).to eq('HIT')
    expect(Nokogiri::HTML(response.body).at_css('#miniforge')).to be_nil

    get path
    expect(cache_status).to eq('HIT')
    expect(Nokogiri::HTML(response.body).at_css('#miniforge')).to be_present
  end

  it 'shares a mapped document warmed by a filtered Building grid' do
    allow(Buildings::BuildDetailPage).to receive(:call).and_call_original
    building
    other = create(:building, :reviewed, name: 'The Second Archive')
    create(:building, :reviewed, name: 'The Museum')
    get buildings_path(format: :json),
        params: { from: 0, to: 10, s: { name_cont: 'Archive' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    href = response.parsed_body.map { |row| row.fetch('street_address') }.find { |entry| entry.fetch('id') == building.id }.fetch('href')
    navigation = Rack::Utils.parse_nested_query(URI.parse(href).query).fetch('navigation')

    get href
    expect(cache_status).to eq('MISS')
    html = response.body
    map = Nokogiri::HTML(html).at_css('#miniforge')
    expect(JSON.parse(map['data-initial-state'])).not_to have_key('search')

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(html)

    nav = Nokogiri::HTML(html).at_css('nav[aria-label="Record navigation"][data-record-navigation]')
    link = nav.at_css('a[rel~="next"]')['href']
    expect(link).to eq(next_building_path(building))
    get link, params: { navigation: }
    expect(response).to redirect_to(building_path(other, navigation:))

    return_link = nav.css('a').find { |anchor| anchor.text.strip == 'Return to search' }['href']
    expect(return_link).to eq("#{building_path(building)}/return_to_search")
    get return_link, params: { navigation: }
    expect(response).to redirect_to(buildings_path(navigation))
    expect(Buildings::BuildDetailPage).to have_received(:call).once
  end

  it 'reads remembered grid filters on click without bypassing the cached page' do
    building
    create(:building, :reviewed, name: 'The Second Archive')
    last = create(:building, :reviewed, name: 'The Third Archive')
    create(:building, :reviewed, name: 'The Museum')
    criteria = { s: { name_cont: 'Archive' }, sort: { '0' => { colId: 'id', sort: 'desc' } } }

    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get buildings_path, params: criteria
    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
    nav = Nokogiri::HTML(response.body).at_css('nav[aria-label="Record navigation"]')
    link = nav.at_css('a[rel~="next"]')['href']
    expect(link).to eq(next_building_path(building))

    get link
    expect(response).to redirect_to(building_path(last, navigation: criteria.merge(results: '1')))

    return_link = nav.css('a').find { |anchor| anchor.text.strip == 'Return to search' }['href']
    get return_link
    expect(response).to redirect_to(buildings_path)
    follow_redirect!
    expect(response).to redirect_to(buildings_path(criteria))

    get return_link, params: { navigation: { results: '1' } }
    expect(response).to redirect_to(buildings_path(results: '1'))
  end

  it 'keeps unused query parameters out of the cached map and document' do
    get path, params: { utm_source: 'grid', peopleParams: { last_name_eq: 'Unused' } }
    expect(cache_status).to eq('MISS')
    public_html = response.body
    expect(public_html).not_to include('utm_source', 'Unused')

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'negotiates HTML when accepted and rejects JSON on a warm detail URL' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get path, headers: { 'Accept' => 'application/json, text/html;q=0.8' }
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)

    allow(Building).to receive(:find).and_call_original
    allow(Buildings::DetailPageCache).to receive(:capture).and_call_original

    get path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil

    get building_path(building, format: :json), params: { view: 'photos' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil
    expect(Building).not_to have_received(:find)
    expect(Buildings::DetailPageCache).not_to have_received(:capture)
  end

  it 'keeps Forge JSON, filters and signed-in views dynamic' do
    get path
    expect(cache_status).to eq('MISS')

    get forge_building_photos_path(building, format: :json)
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    expect(cache_status).to be_nil

    get path, params: { people: '1910' }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')

    sign_in create(:administrator)
    get path
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(response.headers['Cache-Control']).to include('no-store')
  end

  it 'keeps an explicit locality selection and its scoped map private to the visitor' do
    other_locality = create(:locality)
    allow(Buildings::BuildDetailPage).to receive(:call).and_call_original

    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body
    picker = Nokogiri::HTML(response.body).at_css('li[data-locality-picker] turbo-frame#header-locality-picker')
    expect(picker['loading']).to eq('lazy')
    expect(picker.css('form')).to be_empty

    get path, params: { locality_slug: building.locality.slug }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(session[:locality]).to eq(building.locality_id)
    expect(Buildings::BuildDetailPage).to have_received(:call).with(hash_including(map_locality_id: building.locality_id))

    open_session do |visitor|
      visitor.get path
      expect(visitor.response.headers['X-HistoryForge-Buildings-Cache']).to eq('HIT')
      expect(visitor.response.body).to eq(public_html)

      visitor.put set_locality_path(other_locality), params: { return_to: path }
      visitor.follow_redirect!
      expect(visitor.response.headers['X-HistoryForge-Buildings-Cache']).to eq('BYPASS')
      expect(Buildings::BuildDetailPage).to have_received(:call).with(hash_including(map_locality_id: other_locality.id))
    end
    expect(session[:locality]).to eq(building.locality_id)
  end

  it 'renders the same public map and bare links with caching disabled' do
    create(:locality)
    navigation = { results: '1', s: { name_cont: 'Archive' } }
    get building_path(building, navigation:)
    expect(cache_status).to eq('MISS')
    public_html = response.body

    ENV['HF_ACTION_CACHE'] = '0'
    get building_path(building, navigation:)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.body).to eq(public_html)
    expect(response.headers['Set-Cookie']).to be_nil
  end

  it 'delivers the public document if the cache write fails' do
    html_key = satisfy do |key|
      Array(key).first == Buildings::DetailPageCache::NAMESPACE && key.include?('html')
    end
    allow(store).to receive(:write).and_call_original
    allow(store).to receive(:write).with(html_key, any_args).and_return(false)

    get path
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('ERROR')
    public_html = response.body

    allow(store).to receive(:write).with(html_key, any_args).and_call_original
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to eq(public_html)
  end

  it 'delivers anonymous flash on a live page without changing the cached HTML' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    flash = ActionDispatch::Flash::FlashHash.new
    flash.now[:notice] = 'This notice is for this visitor.'
    get path, env: { ActionDispatch::Flash::KEY => flash }
    expect(cache_status).to eq('BYPASS')
    expect(Nokogiri::HTML(response.body).at_css('#alerts').text).to include('This notice is for this visitor.')

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'rechecks review status even when a warm entry survives the change' do
    create(:locality)
    get path
    expect(cache_status).to eq('MISS')

    building.update_columns(reviewed_at: nil)
    get picker_localities_path(return_to: path), headers: { 'Turbo-Frame' => 'header-locality-picker' }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.headers['Cache-Control']).to include('private', 'no-store')
    frame = Nokogiri::HTML.fragment(response.body).at_css('turbo-frame#header-locality-picker')
    expect(frame.at_css('input[name="return_to"]')['value']).to eq(path)

    get path
    expect(response).to redirect_to(root_path)
    expect(response.body).not_to include(building.name)
  end

  it 'expires a split building page when the residents of its predecessor change' do
    predecessor = create(:building, :reviewed, locality: building.locality)
    building.update!(parent: predecessor, hive_year: 1920)
    row = create(:census1910_record, building: predecessor, locality: building.locality, reviewed_at: Time.current)

    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include(row.name)

    row.update!(first_name: 'Corrected')
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include(row.name)
    expect(response.body).to include('Corrected')
  end

  it 'expires a warm page when a neighboring building changes address' do
    neighbor = create(:building, :reviewed, locality: building.locality, lat: building.lat + 0.0001)

    get path
    expect(cache_status).to eq('MISS')

    neighbor.addresses.first.update!(name: 'New Street Name')
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('New Street Name')
  end

  it 'expires cached pages when narrative links or rich text change' do
    story = create(:narrative, created_by: create(:administrator), reviewed_at: Time.current,
                   story: 'The original building story.', sources: 'Local archives.')
    get path
    expect(cache_status).to eq('MISS')

    story.buildings << building
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('The original building story.')

    story.update!(story: 'The revised building story.')
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('The revised building story.')
  end

  it 'refreshes linked people in building narratives on link and name changes' do
    author = create(:person)
    story = create(:narrative, created_by: create(:administrator), reviewed_at: Time.current,
                   story: 'The building story.', sources: 'Local archives.', buildings: [building])
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).not_to include(author.name)

    author.narratives << story
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include(author.name)

    author.update!(first_name: 'Corrected')
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include(author.name)
  end

  it 'serves live HTML when durable invalidation failure suspends a warm entry' do
    get path
    expect(cache_status).to eq('MISS')

    building.update_columns(name: 'Revised Archive Building')
    Setting.insert_all!([{ key: Buildings::DetailPageCache::FAILURE_KEY, value: '1' }])
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(response.body).to include('Revised Archive Building')
  end
end
