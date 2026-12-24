# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Public detail cache after committed record changes', type: :request do
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:guest) { open_session }
  let(:administrator) { track(create(:administrator)) }

  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    Dir.mktmpdir('hf-public-detail-lookups') do |directory|
      @lookup_directory = Pathname.new(directory)
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  before do
    @created_records = []
    @original_settings = {}
    allow(SiteLookupCache).to receive(:directory).and_return(@lookup_directory)
    allow(Rails).to receive(:cache).and_return(store)
  end

  after do
    @original_settings.each do |id, original|
      Setting.find(id).update!(value: original)
    end
    @created_records.reverse_each do |record|
      AuditLog.where(loggable: record).delete_all
      record.class.find_by(id: record.id)&.destroy!
    end
    Current.reset
  end

  def track(record)
    @created_records << record
    record
  end

  def warm(path)
    guest.get path
    expect(guest.response).to have_http_status(:ok)
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('MISS')
    guest.get path
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
    guest.response.body
  end

  def expect_missing(path)
    expect { guest.get path }.to raise_error(ActiveRecord::RecordNotFound)
  end

  def expect_no_sql(path)
    queries = []
    capture = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveRecord::Base.uncached do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        guest.get path
        expect(guest.response).to have_http_status(:ok)
        expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')

        guest.head path
        expect(guest.response).to have_http_status(:ok)
        expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
        expect(guest.response.body).to be_empty
      end
    end
    expect(queries).to be_empty
  end

  def change_setting(key, value)
    setting = Setting.find_by!(key:)
    @original_settings.fetch(setting.id) { @original_settings[setting.id] = setting.value }
    sign_in administrator
    post settings_path(group_id: setting.group.id), params: { settings: { setting.id.to_s => { value: } } }
    expect(response).to redirect_to(settings_path(group_id: setting.group.id))
    expect(setting.reload.value).to eq(value)
  end

  it 'uses warm People, Building and Census GET and HEAD without any SQL' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))

    [person, building, row].each do |record|
      path = polymorphic_path(record)
      warm(path)
      expect_no_sql(path)
    end
  end

  it 'denies guest GET and HEAD after Building and Census review withdrawals commit in FileStore' do
    store = ActiveSupport::Cache::FileStore.new(@lookup_directory.join('detail-pages').to_s)
    allow(Rails).to receive(:cache).and_return(store)
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))

    [building, row].each do |record|
      path = polymorphic_path(record)
      warm(path)
      expect_no_sql(path)

      record.update!(reviewed_at: nil)

      %i[get head].each do |method|
        guest.public_send(method, path)
        expect(guest.response).to have_http_status(:found)
        expect(guest.response.location).to eq("http://www.example.com#{root_path}")
        expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq(method == :head ? 'BYPASS' : nil)
      end
    end
  end

  it 'refreshes cached Person and Census links after publishing a building through its review action' do
    reviewer = track(create(:builder))
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current,
                                          street_house_number: '123', street_name: 'Main', street_suffix: 'St'))
    person_url, census_url = [person, row].map { |record| polymorphic_path(record) }
    building_link = "a[href='#{building_path(building)}']"
    person_page = Nokogiri::HTML(warm(person_url))
    census_page = Nokogiri::HTML(warm(census_url))

    expect(person_page.at_css("a[href='#{census_url}']")).to be_present
    expect(person_page.at_css(building_link)).to be_nil
    expect(census_page.text).to include(row.street_address)
    expect(census_page.at_css(building_link)).to be_nil

    sign_in reviewer
    put review_building_path(building)
    expect(response).to redirect_to(building_path(building))
    expect(building.reload).to be_reviewed
    expect(building.reviewed_by).to eq(reviewer)

    expect(Nokogiri::HTML(warm(person_url)).at_css(building_link).text).to eq(row.street_address)
    expect(Nokogiri::HTML(warm(census_url)).at_css(building_link).text).to eq(building.name)
    [person_url, census_url].each { |path| expect_no_sql(path) }
  end

  it 'applies committed Census publication changes to the next guest request' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))
    person_url, building_url, census_url = [person, building, row].map { |record| polymorphic_path(record) }
    people_link = "#main-header a[href='#{people_path}']"

    expect(warm(person_url)).to include(census_url)
    expect(warm(building_url)).to include(census_url)
    census_html = Nokogiri::HTML(warm(census_url))
    expect(census_html.at_css(people_link)).to be_present
    expect(census_html.at_css("a[href='#{person_url}']")).to be_present

    change_setting('enabled_public_1910', '0')
    guest.get census_url
    expect(guest.response).to have_http_status(:found)
    expect(guest.response.location).to eq("http://www.example.com#{root_path}")
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to be_nil
    expect(warm(person_url)).not_to include(census_url)
    expect(warm(building_url)).not_to include(census_url)

    change_setting('enabled_public_1910', '1')
    person_html = warm(person_url)
    expect(person_html).to include(census_url)
    expect(Nokogiri::HTML(person_html).at_css(people_link)).to be_present
    expect(warm(building_url)).to include(census_url)
    expect(warm(census_url)).to include(person_url)
  end

  it 'keeps a warm Census document when a publication change rolls back' do
    locality = track(create(:locality))
    person = track(create(:person))
    row = track(create(:census1910_record, locality:, person:, reviewed_at: Time.current))
    path = polymorphic_path(row)
    html = warm(path)

    Setting.transaction do
      Setting.find_by!(key: 'enabled_public_1910').update!(value: '0')
      raise ActiveRecord::Rollback
    end

    guest.get path
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
    expect(guest.response.body).to eq(html)
  end

  it 'uses the current Census publication fingerprint after an overlapping old snapshot writes' do
    locality = track(create(:locality))
    person = track(create(:person))
    row = track(create(:census1910_record, locality:, person:, reviewed_at: Time.current))
    path = polymorphic_path(row)
    old_html = warm(path)
    Setting.load
    previous_settings = Current.settings.dup
    change_setting('document_page_title', 'Current public document title')

    # Simulate a request that loaded settings before the commit and captured
    # the generation after it. Its write must carry the previous fingerprint.
    Current.settings = previous_settings
    context = ['http://www.example.com', '', I18n.locale, *ENV.values_at('BASE_URL', 'APP_NAME', 'CENSUS_DATA_LICENSE_URL')]
    entry = CensusRecords::DetailPageCache.capture(definition: row.census_definition, id: row.id, context:)
    expect(entry.write(old_html)).to be(true)
    Setting.unload

    expect(warm(path)).to include('Current public document title')
  ensure
    Setting.unload
  end

  it 'expires each resource after its normal destroy action commits' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, reviewed_at: Time.current))
    [row, building, person].each do |record|
      path = polymorphic_path(record)
      warm(path)
      sign_in administrator
      delete path
      expect(response).to have_http_status(:redirect)
      expect(record.class.exists?(record.id)).to be(false)
      expect_missing(path)
    end
  end

  it 'expires both People pages and linked Census HTML after the normal merge' do
    locality = track(create(:locality))
    source = track(create(:person, description: 'A story transferred by the merge.'))
    target = track(create(:person))
    row = track(create(:census1910_record, locality:, person: source, reviewed_at: Time.current))
    source_path, target_path, census_path = [source, target, row].map { |record| polymorphic_path(record) }

    warm(source_path)
    expect(warm(target_path)).not_to include('A story transferred by the merge.')
    expect(warm(census_path)).to include(source_path)

    sign_in administrator
    post person_merges_path(target), params: { merge_id: source.id }
    expect(response).to redirect_to(target_path)
    expect_missing(source_path)

    expect(warm(target_path)).to include('A story transferred by the merge.', census_path)
    expect(warm(census_path)).to include(target_path)
  end

  it 'expires both Building pages and linked Census HTML after the normal merge' do
    locality = track(create(:locality))
    source = track(create(:building, :reviewed, locality:))
    target = track(create(:building, :reviewed, locality:))
    person = track(create(:person))
    row = track(create(:census1910_record, locality:, person:, building: source, reviewed_at: Time.current))
    source_path, target_path, census_path = [source, target, row].map { |record| polymorphic_path(record) }

    warm(source_path)
    expect(warm(target_path)).not_to include(census_path)
    expect(warm(census_path)).to include(source_path)

    sign_in administrator
    post building_merges_path(target), params: { merge_id: source.id }
    expect(response).to redirect_to(target_path)
    expect_missing(source_path)

    expect(warm(target_path)).to include(census_path)
    expect(warm(census_path)).to include(target_path)
  end
end
