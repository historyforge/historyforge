# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Anonymous Census action cache', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:record) do
    create(:census1910_record, reviewed_at: Time.current, first_name: 'Mabel', middle_name: nil,
                               last_name: 'Brown', family_id: '1')
  end
  let(:path) { census_record_path(year: 1910, id: record.id) }

  around do |example|
    Dir.mktmpdir('census-action-cache') do |directory|
      @cache_directory = Pathname.new(directory)
      example.run
    end
  end

  before do
    allow(CensusRecords::DetailPageCache).to receive(:enabled?).and_return(true)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('HF_CENSUS_ACTION_CACHE_DIR').and_return(@cache_directory.to_s)
  end

  # @param status [String, Regexp] The expected cache outcome for a successful public response.
  # @return [String] The rendered historical document.
  def get_public_document(status, client: self, **options)
    client.get path, **options
    result = client.response
    expect(result).to have_http_status(:ok)
    expect(result.headers['X-HistoryForge-Census-Cache']).to match(status)
    expect(result.headers['Cache-Control']).to include('no-store')
    expect(result.headers['Set-Cookie']).to be_nil
    result.body
  end

  it 'serves the same complete HTML to independent anonymous sessions' do
    cold = get_public_document('MISS')
    expect(Nokogiri::HTML(cold).at_css('h1').text).to eq('Brown, Mabel')

    navigation = { results: '1', s: { last_name_eq: 'Brown' } }
    warm = get_public_document('HIT', client: open_session, headers: { 'Accept' => '*/*' }, params: { navigation: })
    expect(warm).to eq(cold)

    files = @cache_directory.glob('**/*').select(&:file?)
    expect(files.size).to eq(1)
    expect(files.first.size).to be < cold.bytesize
  end

  it 'keeps form controls and staff writes independent of the public response' do
    get_public_document('MISS')
    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
    expect(Nokogiri::HTML(response.body).at_css('.census-record-actions a:has(.fa-pencil)')).to be_present

    put path, params: { census_record: { first_name: 'Hazel' } }
    expect(response).to have_http_status(:redirect)

    html = get_public_document('MISS', client: open_session)
    expect(Nokogiri::HTML(html).at_css('h1').text).to eq('Brown, Hazel')
    expect(Nokogiri::HTML(html).at_css('.census-record-actions a:has(.fa-pencil)')).to be_nil
    expect(@cache_directory.glob('**/*').count(&:file?)).to eq(1)
  end

  it 'renders a public document if the cache file cannot be written' do
    store = CensusRecords::DetailPageCache.store
    allow(CensusRecords::DetailPageCache).to receive(:store).and_return(store)
    allow(store).to receive(:write).and_raise(Errno::ENOSPC)

    expect(get_public_document('MISS')).to include('Brown, Mabel')
  end

  it 'bypasses JSON, Forge, fragments, locality overrides, and other query variants' do
    cold = get_public_document('MISS')

    get path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('id' => record.id)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil

    [
      { forge_view: '1' },
      { record_fragment: 'navigation' },
      { record_fragment: 'localities' },
      { locality_slug: record.locality.slug },
      { campaign: 'test' }
    ].each do |params|
      get(path, params:)
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
    end

    expect(get_public_document('HIT')).to eq(cold)
  end

  it 'renders a CMS-customized page after the ordinary page has been cached' do
    get_public_document('MISS')
    Cms::Page.create!(controller: 'CensusRecords::MainController', action: 'show',
                      title: 'Census display', template: '<p>Custom census introduction</p>{{content}}')

    get path
    expect(response).to have_http_status(:ok)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
    expect(response.body).to include('Custom census introduction')
  end

  it 'bypasses a warm entry when the action cache is disabled' do
    cold = get_public_document('MISS')
    allow(CensusRecords::DetailPageCache).to receive(:enabled?).and_return(false)

    get path
    expect(response).to have_http_status(:ok)
    expect(response.body).to eq(cold)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
  end

  it 'refreshes the census page when a linked building or locality changes' do
    building = create(:building, :reviewed, locality: record.locality, name: 'Old Mill')
    record.update!(building:)
    expect(get_public_document('MISS')).to include('Old Mill')

    building.update!(name: 'New Mill')
    expect(get_public_document('MISS')).to include('New Mill')

    record.locality.update!(name: 'River Crossing', short_name: 'Crossing')
    expect(get_public_document('MISS')).to include('Crossing')
  end

  it 'refreshes household entries after edits, moves, joins, and deletes' do
    fellow = create(:census1910_record, locality: record.locality, enum_dist: record.enum_dist,
                                        dwelling_number: record.dwelling_number, family_id: record.family_id,
                                        reviewed_at: Time.current, first_name: 'James')
    expect(get_public_document('MISS')).to include('James')

    fellow.update!(first_name: 'Samuel')
    expect(get_public_document('MISS')).to include('Samuel')
    expect(get_public_document('HIT')).not_to include('James')

    fellow.update_columns(family_id: '2')
    expect(get_public_document('MISS')).not_to include('Samuel')

    fellow.update!(family_id: record.family_id)
    expect(get_public_document('MISS')).to include('Samuel')

    fellow.destroy!
    expect(get_public_document(/HIT|MISS/)).not_to include('Samuel')
  end

  it 'refreshes the household after bulk visibility changes' do
    fellow = create(:census1910_record, locality: record.locality, enum_dist: record.enum_dist,
                                        dwelling_number: record.dwelling_number, family_id: record.family_id,
                                        first_name: 'Clementine')
    expect(get_public_document('MISS')).not_to include('Clementine')

    Census1910Record.where(id: fellow.id).update_all(reviewed_at: Time.current)
    expect(get_public_document('MISS')).to include('Clementine')

    Census1910Record.where(id: fellow.id).update_all(reviewed_at: nil)
    expect(get_public_document(/HIT|MISS/)).not_to include('Clementine')
  end

  it 'checks record and year visibility before serving a warm response' do
    cold = get_public_document('MISS')
    expect(get_public_document('HIT')).to eq(cold)

    setting = Setting.find_by!(key: 'enabled_public_1910')
    setting.update!(value: '0')
    get path
    expect(response).to redirect_to(root_path)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil

    setting.update!(value: '1')
    get path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Brown, Mabel')

    record.update_columns(reviewed_at: nil)
    get path
    expect(response).to redirect_to(root_path)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
  end

  it 'checks live settings even when the shared settings snapshot is stale' do
    get_public_document('MISS')
    setting = Setting.find_by!(key: 'enabled_public_1910')
    setting.update_columns(value: '0')
    allow(Setting).to receive(:load).and_wrap_original do |load|
      load.call
      Current.settings[setting.key] = true
    end

    get path
    expect(response).to redirect_to(root_path)
    expect(response.headers['X-HistoryForge-Census-Cache']).to be_nil
  end
end
