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
    response.headers['X-HistoryForge-People-Cache']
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

  it 'bypasses the shared document for explicit navigation, Forge, Turbo frames, and locality fragments' do
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body

    [
      { params: { navigation: { results: '1' } } },
      { params: { forge_view: '1' } },
      { headers: { 'Turbo-Frame' => 'person-record-localities' } }
    ].each do |options|
      get path, **options
      expect(response).to have_http_status(:ok)
      expect(cache_status).to eq('BYPASS'), "expected #{options.inspect} to bypass"
    end

    get path, params: { record_fragment: 'localities' }
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(Nokogiri::HTML.fragment(response.body).at_css('turbo-frame#person-record-localities')).to be_present

    get path
    expect(cache_status).to eq('HIT')
    expect(response.body).to eq(public_html)
  end

  it 'shares one Person document across different locality selections' do
    first_locality, second_locality = create_list(:locality, 2)

    put set_locality_path(first_locality), params: { return_to: path }
    get path
    expect(cache_status).to eq('MISS')
    public_html = response.body
    menu = Nokogiri::HTML(public_html).at_css('#person-record-localities')
    expect(menu.at_css('.dropdown-toggle').text).to eq('Localities')
    expect(menu.css('form')).to be_empty

    get path, params: { record_fragment: 'localities' }
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(Nokogiri::HTML.fragment(response.body).at_css('.dropdown-toggle').text).to eq(first_locality.short_name)

    open_session do |visitor|
      visitor.put set_locality_path(second_locality), params: { return_to: path }
      visitor.get path
      expect(visitor.response.headers['X-HistoryForge-People-Cache']).to eq('HIT')
      expect(visitor.response.body).to eq(public_html)

      visitor.get path, params: { record_fragment: 'localities' }
      expect(visitor.response.headers['Cache-Control']).to include('no-store')
      menu = Nokogiri::HTML.fragment(visitor.response.body).at_css('#person-record-localities')
      expect(menu.at_css('.dropdown-toggle').text).to eq(second_locality.short_name)
      expect(menu.at_css('[aria-current="true"]').text).to include(second_locality.short_name)
      expect(menu.at_css('input[name="return_to"]')['value']).to eq(path)
    end
  end

  it 'caches negotiated HTML and bypasses an explicit format suffix' do
    get path, headers: { 'Accept' => '*/*' }
    expect(cache_status).to eq('MISS')

    get path, headers: { 'Accept' => 'application/json, text/html;q=0.8' }
    expect(response.media_type).to eq('text/html')
    expect(cache_status).to eq('HIT')

    get person_path(person, format: :html)
    expect(response).to have_http_status(:ok)
    expect(cache_status).to eq('BYPASS')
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

  it 'leaves the ordinary HTML response in place when caching is disabled' do
    ENV['HF_ACTION_CACHE'] = '0'
    get path

    expect(response).to have_http_status(:ok)
    expect(cache_status).to be_nil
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
