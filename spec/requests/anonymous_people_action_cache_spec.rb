# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Anonymous Person detail action cache', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:person) { create(:person, description: '<p>A local historian.</p>') }
  let(:path) { person_path(person) }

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
    response.headers['X-HistoryForge-Detail-Cache']
  end

  it 'reuses the full public document without rebuilding the detail page or writing a session' do
    allow(People::BuildDetailPage).to receive(:call).and_call_original

    get path
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).at_css('h1').text).to eq(person.name)
    expect(response.headers['Set-Cookie']).to be_nil
    public_html = response.body

    get path
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
    expect(response.headers['Set-Cookie']).to be_nil
    expect(People::BuildDetailPage).to have_received(:call).once
  end

  it 'uses the same record and cache key for a zero-padded decimal ID' do
    record = create(:person, id: 80_018)
    get person_path("0#{record.id}")
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).at_css('h1').text).to eq(record.name)
    public_html = response.body

    get person_path(record)
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'reuses warm HTML for HEAD and leaves both kinds of cold misses unpopulated' do
    allow(store).to receive(:write).and_call_original
    allow(People::BuildDetailPage).to receive(:call).and_call_original

    head path
    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
    expect(cache_status).to eq('BYPASS')
    expect(store).not_to have_received(:write).with(
      satisfy { |key| Array(key).first.to_s.start_with?('people-public-detail') }, any_args
    )

    get path
    expect(cache_status).to eq('MISS')
    head path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(response.body).to be_empty
    expect(cache_status).to eq('HIT')
    expect(People::BuildDetailPage).to have_received(:call).twice

    store.delete_matched(%r{\Apeople-public-detail/.*/html/})
    head path
    expect(cache_status).to eq('BYPASS')
    expect(response.body).to be_empty
    get path
    expect(cache_status).to eq('MISS')
  end

  it 'serves Forge and the private locality picker independently of the cached document' do
    create_list(:locality, 2)
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get forge_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(Nokogiri::HTML(response.body).at_css('main.forge-embedded-record')).to be_present

    get picker_localities_path(return_to: path), headers: { 'Turbo-Frame' => 'header-locality-picker' }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.headers['Cache-Control']).to include('private', 'no-store')
    expect(Nokogiri::HTML.fragment(response.body).element_children.map(&:name)).to eq(['turbo-frame'])
    expect(Nokogiri::HTML.fragment(response.body).at_css('turbo-frame#header-locality-picker form')).to be_present

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'shares one document between a direct link and grids with different criteria' do
    allow(People::BuildDetailPage).to receive(:call).and_call_original
    other = create(:person, last_name: person.last_name)
    create(:locality)
    create(:locality)
    get path
    expect(cache_status).to eq('MISS')
    html = response.body

    [{}, { s: { names_last_name_eq: person.last_name }, sort: { '0' => { colId: 'id', sort: 'asc' } } }].each do |criteria|
      get people_path(format: :json), params: { from: 0, to: 10, **criteria }
      href = response.parsed_body.map { |row| row.fetch('name') }.find { |name| name.fetch('id') == person.id }.fetch('href')
      navigation = Rack::Utils.parse_nested_query(URI.parse(href).query).fetch('navigation')

      get href
      expect(cache_status).to eq('HIT')
      expect(response.body).to eq(html)

      nav = Nokogiri::HTML(html).at_css('nav[aria-label="Record navigation"][data-record-navigation]')
      link = nav.at_css('a[rel~="next"]')['href']
      expect(link).to eq(next_person_path(person))
      get link, params: { navigation: }
      expect(response).to redirect_to(person_path(other, navigation:))

      return_link = nav.css('a').find { |anchor| anchor.text.strip == 'Return to search' }['href']
      expect(return_link).to eq("#{person_path(person)}/return_to_search")
      get return_link, params: { navigation: }
      expect(response).to redirect_to(people_path(navigation))

      get picker_localities_path(return_to: href), headers: { 'Turbo-Frame' => 'header-locality-picker' }
      menu = Nokogiri::HTML.fragment(response.body)
      expect(menu.at_css('input[name="return_to"]')['value']).to eq(href)
    end
    expect(People::BuildDetailPage).to have_received(:call).once
  end

  it 'reads remembered grid filters on click without bypassing the cached page' do
    person
    create(:person, last_name: person.last_name)
    last = create(:person, last_name: person.last_name)
    create(:person)
    criteria = { s: { names_last_name_eq: person.last_name }, sort: { '0' => { colId: 'id', sort: 'desc' } } }

    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get people_path, params: criteria
    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
    nav = Nokogiri::HTML(response.body).at_css('nav[aria-label="Record navigation"]')
    link = nav.at_css('a[rel~="next"]')['href']
    expect(link).to eq(next_person_path(person))

    get link
    expect(response).to redirect_to(person_path(last, navigation: criteria.merge(results: '1')))

    return_link = nav.css('a').find { |anchor| anchor.text.strip == 'Return to search' }['href']
    get return_link
    expect(response).to redirect_to(people_path)
    follow_redirect!
    expect(response).to redirect_to(people_path(criteria))

    get return_link, params: { navigation: { results: '1' } }
    expect(response).to redirect_to(people_path(results: '1'))
  end

  it 'shares the normal document across unused query and request body parameters' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    get path, params: { utm_source: 'grid', record_fragment: 'localities' }
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)

    get path, params: { unused: 'body' }, as: :json, headers: { 'Accept' => 'text/html' }
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'shares one Person document across different locality selections' do
    first_locality, second_locality = create_list(:locality, 2)

    put set_locality_path(first_locality), params: { return_to: path }
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body
    menu = Nokogiri::HTML(public_html).at_css('li[data-locality-picker]')
    expect(menu.at_css('a[data-locality-picker-label]').text.strip).to eq('Localities')
    expect(menu.at_css('turbo-frame#header-locality-picker[loading=eager]')).to be_present
    expect(menu.css('form')).to be_empty

    picker_path = picker_localities_path(return_to: path)
    get picker_path
    expect(response.headers['Cache-Control']).to include('no-store')
    selected = Nokogiri::HTML.fragment(response.body).at_css('[aria-current="true"]')
    expect(selected['data-locality-label']).to eq(first_locality.short_name)

    open_session do |visitor|
      visitor.put set_locality_path(second_locality), params: { return_to: path }
      visitor.get path
      expect(visitor.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
      expect(visitor.response.body).to eq(public_html)

      visitor.get picker_path
      expect(visitor.response.headers['Cache-Control']).to include('no-store')
      menu = Nokogiri::HTML.fragment(visitor.response.body).at_css('#header-locality-picker')
      expect(menu.at_css('[aria-current="true"]')['data-locality-label']).to eq(second_locality.short_name)
      expect(menu.at_css('input[name="return_to"]')['value']).to eq(path)
    end
  end

  it 'keeps an explicit locality selection and shows it on the next cached page' do
    locality, = create_list(:locality, 2)
    get path
    expect(cache_status).to eq('MISS')

    get path, params: { locality_slug: locality.slug }
    expect(cache_status).to eq('BYPASS')

    get path
    expect(cache_status).to eq('HIT')
    get picker_localities_path(return_to: path)
    selected = Nokogiri::HTML.fragment(response.body).at_css('[aria-current="true"]')
    expect(selected['data-locality-label']).to eq(locality.short_name)
  end

  it 'shares negotiated HTML and the explicit HTML route in one cache entry' do
    get person_path(person, format: :html)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('MISS')
    public_html = response.body

    ['*/*', 'application/json, text/html;q=0.8'].each do |accept|
      get path, headers: { 'Accept' => accept }
      expect(response.media_type).to eq('text/html')
      expect(cache_status).to eq('HIT')
      expect(response.body).to eq(public_html)
    end
  end

  it 'returns an empty 406 without looking up the record or consulting its warm cache' do
    get path
    expect(cache_status).to eq('MISS')
    allow(Person).to receive(:find).and_call_original
    allow(People::DetailPageCache).to receive(:capture).and_call_original

    get path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil

    get person_path(person, format: :json), headers: { 'Accept' => 'text/html' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
    expect(cache_status).to be_nil
    expect(Person).not_to have_received(:find)
    expect(People::DetailPageCache).not_to have_received(:capture)
  end

  it 'renders an anonymous flash without sharing it in the cached document' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    notice = 'This message is for the current visitor.'
    flash = ActionDispatch::Flash::FlashHash.new
    flash.now[:notice] = notice
    get path, env: { ActionDispatch::Flash::KEY => flash }
    expect(cache_status).to eq('BYPASS')
    expect(Nokogiri::HTML(response.body).at_css('#alerts').text).to include(notice)

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'renders signed-in requests without reusing anonymous HTML' do
    allow(People::BuildDetailPage).to receive(:call).and_call_original

    get path
    expect(cache_status).to eq('MISS')

    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(People::BuildDetailPage).to have_received(:call).twice
  end

  it 'refreshes a warm document when a linked census row changes' do
    row = create(:census1910_record, person:, age: 30, reviewed_at: Time.current)
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('1910')
    get path
    expect(cache_status).to eq('HIT')

    row.update!(reviewed_at: nil)
    get path

    expect(cache_status).to eq('MISS')
    expect(response.body).not_to include('Census appearance')
  end

  it 'refreshes a warm document when a narrative is attached and its rich text changes' do
    narrative = create(:narrative, created_by: create(:administrator), reviewed_at: Time.current,
                       story: 'A newly attached narrative.', sources: 'Local archives.')
    get path
    expect(cache_status).to eq('MISS')

    person.narratives << narrative
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('A newly attached narrative.')

    narrative.update!(story: 'A revised narrative.')
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('A revised narrative.')
  end

  it 'shows only readable buildings on Person narratives, including on a cache hit' do
    reviewed = create(:building, :reviewed)
    unreviewed = create(:building, reviewed_at: nil)
    narrative = create(
      :narrative,
      created_by: create(:administrator),
      reviewed_at: Time.current,
      story: 'A narrative about both properties.',
      sources: 'Local archives.',
      people: [person],
      buildings: [reviewed, unreviewed]
    )
    narrative_links = "#narrative_#{narrative.id} a"

    %w[MISS HIT].each do |status|
      get path
      expect(response).to have_http_status(:ok)
      expect(cache_status).to eq(status)
      links = Nokogiri::HTML(response.body).css(narrative_links).map { |link| link['href'] }
      expect(links).to contain_exactly(building_path(reviewed))
    end

    reviewed.update!(reviewed_at: nil)
    get path
    expect(cache_status).to eq('MISS')
    expect(Nokogiri::HTML(response.body).css(narrative_links)).to be_empty

    sign_in create(:administrator)
    get path
    expect(cache_status).to eq('BYPASS')
    links = Nokogiri::HTML(response.body).css(narrative_links).map { |link| link['href'] }
    expect(links).to include(
      building_path(reviewed),
      building_path(unreviewed),
      edit_person_narrative_path(person, narrative)
    )
  end

  it 'uses the current public census settings even with a warm cache generation' do
    create(:census1910_record, person:, age: 30, reviewed_at: Time.current)
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('Census appearance')

    Setting.find_by!(key: 'enabled_public_1910').update_columns(value: '0')
    get path

    expect(cache_status).to eq('MISS')
    expect(response.body).not_to include('Census appearance')
  end

  it 'renders the same public document when caching is disabled' do
    first_locality, = create_list(:locality, 2)
    put set_locality_path(first_locality), params: { return_to: path }
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    ENV['HF_ACTION_CACHE'] = '0'
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
    expect(response.body).to eq(public_html)
    expect(response.headers['Set-Cookie']).to be_nil

    get picker_localities_path(return_to: path)
    selected = Nokogiri::HTML.fragment(response.body).at_css('[aria-current="true"]')
    expect(selected['data-locality-label']).to eq(first_locality.short_name)
  end

  it 'returns the public document if HTML population fails' do
    html_key = satisfy { |key| Array(key).first == People::DetailPageCache::NAMESPACE && key.include?('html') }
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

  it 'renders current content when a durable invalidation failure suspends a warm entry' do
    get path
    expect(cache_status).to eq('MISS')
    expect(response.body).to include('A local historian.')

    person.update_columns(description: '<p>A newly revised biography.</p>')
    Setting.insert_all!([{ key: People::DetailPageCache::FAILURE_KEY, value: '1' }])
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(response.body).to include('A newly revised biography.')
  end
end
