# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'stringio'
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

  def nearby_link(html, building_url)
    Nokogiri::HTML(html).at_css("#miniforge #building-list a[href='#{building_url}']")
  end

  def expect_only_marker_queries(path)
    queries = []
    capture = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveRecord::Base.uncached do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        guest.get path
        expect(guest.response).to have_http_status(:ok)
        expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')

        expect(queries).to contain_exactly(a_string_matching(/SELECT .* FROM detail_page_generations WHERE/i))
        queries.clear

        guest.head path
        expect(guest.response).to have_http_status(:ok)
        expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
        expect(guest.response.body).to be_empty
      end
    end
    expect(queries).to contain_exactly(a_string_matching(/SELECT .* FROM detail_page_generations WHERE/i))
  end

  def change_setting(key, value)
    setting = Setting.find_by!(key:)
    @original_settings.fetch(setting.id) { @original_settings[setting.id] = setting.value }
    sign_in administrator
    post settings_path(group_id: setting.group.id), params: { settings: { setting.id.to_s => { value: } } }
    expect(response).to redirect_to(settings_path(group_id: setting.group.id))
    expect(setting.reload.value).to eq(value)
  end

  def run_people_task(name, people:, apply:, before: nil)
    previous_apply, previous_before = ENV.values_at('APPLY', 'BEFORE')
    previous_stdout = $stdout
    ENV['APPLY'] = apply
    ENV['BEFORE'] = before
    $stdout = output = StringIO.new
    # Scope all reads and writes by the task to records owned by this example.
    Person.where(id: people.map(&:id)).scoping(all_queries: true) do
      Rake.with_application do
        Rake::Task.define_task(:environment)
        load Rails.root.join('lib/tasks/people.rake')
        Rake::Task["people:#{name}"].invoke
      end
    end
    output.string
  ensure
    ENV['APPLY'] = previous_apply
    ENV['BEFORE'] = previous_before
    $stdout = previous_stdout
  end

  context 'with the Census fragment prototype' do
    around do |example|
      Rails.configuration.x.detail_pages.benchmark_fragments = true
      example.run
    ensure
      Rails.configuration.x.detail_pages.delete(:benchmark_fragments)
    end

    let(:household) { { locality: track(create(:locality)), enum_dist: '2', family_id: '4', reviewed_at: Time.current } }
    let(:row) do
      track(create(:census1910_record, **household, person: track(create(:person)), first_name: 'Alice', line_number: 1))
    end
    let(:path) { polymorphic_path(row) }

    it 'reuses both sections across a layout change and keeps reviewer fields private' do
      track(create(:census1910_record, **household, first_name: 'VisiblePeer', line_number: 2))
      track(create(:census1910_record, **household, first_name: 'HiddenPeer', line_number: 3, reviewed_at: nil))
      html = warm(path)
      expect(html).to include('VisiblePeer')
      expect(html).not_to include('HiddenPeer', 'census1910_record_person_id')

      sign_in administrator
      get path
      expect(response.headers['X-HistoryForge-Detail-Cache']).to eq('BYPASS')
      expect(response.parsed_body.at_css('.census1910_record_person_id .integer').text).to eq(row.person_id.to_s)
      expect(response.body).to include('HiddenPeer')

      allow(DetailPages::LayoutAssets).to receive(:version).and_return('next-layout')
      reads = []
      listener = ->(event) { reads << event.payload[:hit] if event.payload[:key].to_s.include?('fragment') }
      ActiveSupport::Notifications.subscribed(listener, 'cache_read.active_support') { guest.get path }
      expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('MISS')
      expect(reads).to eq([true, true])
      expect(guest.response.body).to eq(html)
      expect_only_marker_queries(path)
    end

    it 'rejects stale sections after committed edits and review withdrawals' do
      peer = track(create(:census1910_record, **household, first_name: 'VisiblePeer', line_number: 2))
      expect(warm(path)).to include('VisiblePeer')
      peer.update!(reviewed_at: nil)
      expect(warm(path)).not_to include('VisiblePeer')
      row.update!(first_name: 'ChangedName')
      expect(warm(path)).to include('ChangedName')
      row.update!(reviewed_at: nil)
      %i[get head].each do |method|
        guest.public_send(method, path)
        expect(guest.response).to have_http_status(:found)
        expect(guest.response.location).to eq("http://www.example.com#{root_path}")
      end
    end
  end

  it 'uses one marker query per warm People, Building and Census GET and HEAD' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))

    [person, building, row].each do |record|
      path = polymorphic_path(record)
      warm(path)
      expect_only_marker_queries(path)
    end
  end

  it 'refreshes only the changed Person across FileStore instances when birth-year recalculation is applied' do
    directory = @lookup_directory.join('detail-pages').to_s
    reader = ActiveSupport::Cache::FileStore.new(directory)
    writer = ActiveSupport::Cache::FileStore.new(directory)
    allow(Rails).to receive(:cache).and_return(reader)
    locality = track(create(:locality))
    shifted = track(create(:person))
    unrelated = track(create(:person))
    track(create(:census1910_record, locality:, person: shifted, age: 30, reviewed_at: Time.current))
    shifted.reload.update_columns(birth_year: 1870)
    person_url = person_path(shifted)
    unrelated_url = person_path(unrelated)

    expect(warm(person_url)).to include('About 1870')
    warm(unrelated_url)
    people = [shifted, unrelated]

    allow(Rails).to receive(:cache).and_return(writer)
    dry_run = JSON.parse(run_people_task('recalculate_birth_years', people:, apply: nil))
    expect(dry_run).to include('mode' => 'dry_run', 'examined' => 2, 'changed' => 1)
    expect(shifted.reload.birth_year).to eq(1870)

    allow(Rails).to receive(:cache).and_return(reader)
    expect_only_marker_queries(person_url)
    expect_only_marker_queries(unrelated_url)

    allow(Rails).to receive(:cache).and_return(writer)
    apply = JSON.parse(run_people_task('recalculate_birth_years', people:, apply: '1'))
    expect(apply).to include('mode' => 'apply', 'examined' => 2, 'changed' => 1, 'skipped_concurrent_changes' => 0)
    expect(shifted.reload.birth_year).to eq(1880)

    allow(Rails).to receive(:cache).and_return(reader)
    expect_only_marker_queries(unrelated_url)
    refreshed = warm(person_url)
    expect(refreshed).to include('About 1880')
    expect(refreshed).not_to include('About 1870')
    expect_only_marker_queries(person_url)
  end

  it 'refreshes only the legacy Person whose death year was marked exact across FileStore instances' do
    directory = @lookup_directory.join('detail-pages').to_s
    reader = ActiveSupport::Cache::FileStore.new(directory)
    writer = ActiveSupport::Cache::FileStore.new(directory)
    allow(Rails).to receive(:cache).and_return(reader)
    cutoff = Time.utc(2015, 1, 1)
    legacy_time = cutoff - 1.day
    legacy = track(create(:person, death_year: 1930, is_death_year_estimated: true, updated_at: legacy_time))
    exact = track(create(:person, death_year: 1940, is_death_year_estimated: false, updated_at: legacy_time))
    boundary = track(create(:person, death_year: 1950, is_death_year_estimated: true, updated_at: cutoff))
    later = track(create(:person, death_year: 1960, is_death_year_estimated: true, updated_at: cutoff + 1.day))
    people = [legacy, exact, boundary, later]
    unchanged_urls = [exact, boundary, later].map { |person| person_path(person) }
    person_url = person_path(legacy)

    expect(warm(person_url)).to include('About 1930')
    unchanged_urls.each { |path| warm(path) }

    allow(Rails).to receive(:cache).and_return(writer)
    dry_run = run_people_task('mark_legacy_death_years_exact', people:, apply: nil, before: cutoff.iso8601)
    expect(dry_run.strip).to eq('1 death years would be marked exact.')
    expect(legacy.reload).to have_attributes(is_death_year_estimated: true, updated_at: legacy_time)

    allow(Rails).to receive(:cache).and_return(reader)
    [person_url, *unchanged_urls].each { |path| expect_only_marker_queries(path) }

    allow(Rails).to receive(:cache).and_return(writer)
    applied = run_people_task('mark_legacy_death_years_exact', people:, apply: '1', before: cutoff.iso8601)
    expect(applied.strip).to eq('Marked 1 death years exact.')
    expect(legacy.reload).to have_attributes(death_year: 1930, is_death_year_estimated: false)
    expect(exact.reload).to have_attributes(is_death_year_estimated: false, updated_at: legacy_time)
    expect(boundary.reload).to have_attributes(is_death_year_estimated: true, updated_at: cutoff)
    expect(later.reload).to have_attributes(is_death_year_estimated: true, updated_at: cutoff + 1.day)

    allow(Rails).to receive(:cache).and_return(reader)
    rendered = Nokogiri::HTML(warm(person_url))
    death_row = rendered.css('table[aria-label="Person details"] tr').find { |row| row.at_css('th').text == 'Died' }
    expect(death_row.at_css('td').text).to eq('1930')
    expect_only_marker_queries(person_url)
    unchanged_urls.each { |path| expect_only_marker_queries(path) }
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
      expect_only_marker_queries(path)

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
    unrelated_person = track(create(:person))
    building = track(create(:building, locality:))
    neighbor = track(create(:building, :reviewed, locality:, lat: 42.4426, lon: -76.4908))
    distant = track(create(:building, :reviewed, locality:, lat: 42.6, lon: -76.4))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current,
                                          street_house_number: '123', street_name: 'Main', street_suffix: 'St'))
    person_url, census_url = [person, row].map { |record| polymorphic_path(record) }
    building_url = building_path(building)
    neighbor_url = building_path(neighbor)
    unaffected_paths = [person_path(unrelated_person), building_path(distant)]
    unaffected_paths.each { |path| warm(path) }
    building_link = "a[href='#{building_url}']"
    person_page = Nokogiri::HTML(warm(person_url))
    census_page = Nokogiri::HTML(warm(census_url))

    expect(person_page.at_css("a[href='#{census_url}']")).to be_present
    expect(person_page.at_css(building_link)).to be_nil
    expect(census_page.text).to include(row.street_address)
    expect(census_page.at_css(building_link)).to be_nil
    expect(nearby_link(warm(neighbor_url), building_url)).to be_nil

    sign_in reviewer
    put review_building_path(building)
    expect(response).to redirect_to(building_url)
    expect(building.reload).to be_reviewed
    expect(building.reviewed_by).to eq(reviewer)

    expect(Nokogiri::HTML(warm(person_url)).at_css(building_link).text).to eq(row.street_address)
    expect(Nokogiri::HTML(warm(census_url)).at_css(building_link).text).to eq(building.name)
    expect(nearby_link(warm(neighbor_url), building_url)).to be_present
    [person_url, census_url, neighbor_url, *unaffected_paths].each { |path| expect_only_marker_queries(path) }
  end

  it 'reuses public map layers across misses until a committed overlay change' do
    locality = track(create(:locality))
    first, second = Array.new(2) { building_path(track(create(:building, :reviewed, locality:))) }
    layer = track(MapOverlay.create!(name: 'First atlas', active: true, localities: [locality]))
    other = track(MapOverlay.create!(name: 'Other atlas', active: true))
    layers = lambda do |html|
      state = Nokogiri::HTML(html).at_css('#miniforge')['data-initial-state']
      JSON.parse(state).fetch('layers').fetch('layers')
    end
    initial = layers.call(warm(first))
    expect(initial.pluck('id')).to include(layer.id, other.id)

    queries = []
    listener = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') do
      expect(layers.call(warm(second))).to eq(initial)
    end
    expect(queries.grep(/FROM "map_overlays"/)).to be_empty

    get first, params: { locality_slug: locality.slug }
    expect(response.headers['X-HistoryForge-Detail-Cache']).to eq('BYPASS')
    expect(layers.call(response.body).pluck('id')).to eq([layer.id])

    layer.update!(name: 'Revised atlas')
    expect(layers.call(warm(first)).pluck('name')).to include('Revised atlas')
    other.destroy!
    expect(layers.call(warm(second)).pluck('id')).not_to include(other.id)
    added = track(MapOverlay.create!(name: 'New atlas', active: true))
    expect(layers.call(warm(first)).pluck('id')).to include(added.id)
  end

  it 'refreshes the old and new nearby lists after a move, then reflects address changes and deletion' do
    locality = track(create(:locality))
    address = build(:address, house_number: '41', prefix: nil, name: 'Lantern', suffix: 'St')
    moving = track(create(:building, :reviewed, locality:, addresses: [address], lat: 42.42, lon: -76.49))
    old_neighbor = track(create(:building, :reviewed, locality:, lat: 42.4203, lon: -76.49))
    new_neighbor = track(create(:building, :reviewed, locality:, lat: 42.4503, lon: -76.49))
    distant = track(create(:building, :reviewed, locality:, lat: 42.6, lon: -76.4))
    moving_url, old_url, new_url, distant_url = [moving, old_neighbor, new_neighbor, distant].map do |building|
      building_path(building)
    end

    expect(nearby_link(warm(old_url), moving_url).text.squish).to include('41 Lantern St')
    expect(nearby_link(warm(new_url), moving_url)).to be_nil
    warm(distant_url)

    moving.update!(lat: 42.45)
    expect(nearby_link(warm(old_url), moving_url)).to be_nil
    expect(nearby_link(warm(new_url), moving_url).text.squish).to include('41 Lantern St')
    expect_only_marker_queries(distant_url)

    address.update!(house_number: '51')
    updated_link = nearby_link(warm(new_url), moving_url).text.squish
    expect(updated_link).to include('51 Lantern St')
    expect(updated_link).not_to include('41 Lantern St')
    [old_url, distant_url].each { |path| expect_only_marker_queries(path) }

    sign_in administrator
    delete moving_url
    expect(response).to redirect_to(buildings_path)
    expect(nearby_link(warm(new_url), moving_url)).to be_nil
    [old_url, distant_url].each { |path| expect_only_marker_queries(path) }
  end

  it 'refreshes the primary postal code in structured data without expiring nearby maps' do
    locality = track(create(:locality))
    address = build(:address, is_primary: true, postal_code: '14850')
    building = track(create(:building, :reviewed, locality:, addresses: [address]))
    neighbor = track(create(:building, :reviewed, locality:, lat: building.lat + 0.0001))
    postal_code = lambda do
      script = Nokogiri::HTML(warm(building_path(building))).at_css('script[type="application/ld+json"]')
      JSON.parse(script.text).fetch('address').fetch('postalCode')
    end

    warm(building_path(neighbor))
    expect(postal_code.call).to eq('14850')
    address.update!(postal_code: '14853')
    expect(postal_code.call).to eq('14853')
    expect_only_marker_queries(building_path(neighbor))
  end

  it 'refreshes the building link after an address edit and removes a deleted shared narrative' do
    locality = track(create(:locality))
    person = track(create(:person))
    unrelated_person = track(create(:person))
    address = build(:address, house_number: '41', prefix: nil, name: 'Lantern', suffix: 'St')
    building = track(create(:building, :reviewed, locality:, addresses: [address]))
    distant = track(create(:building, :reviewed, locality:, lat: 42.6, lon: -76.4))
    narrative = track(create(:narrative, created_by: administrator, reviewed_at: Time.current,
                                         story: 'Memories of Lantern Street', sources: 'Community archive',
                                         people: [person], buildings: [building]))
    person_url = person_path(person)
    building_url = building_path(building)
    other_paths = [person_path(unrelated_person), building_path(distant)]
    other_paths.each { |path| warm(path) }
    narrative_selector = "#narrative_#{narrative.id}"
    building_link = "#{narrative_selector} a[href='#{building_url}']"

    expect(Nokogiri::HTML(warm(person_url)).at_css(building_link).text.squish).to include('41 Lantern St')

    address.update!(house_number: '51')
    expect(Nokogiri::HTML(warm(person_url)).at_css(building_link).text.squish).to include('51 Lantern St')
    expect(Nokogiri::HTML(warm(building_url)).at_css(narrative_selector)).to be_present
    other_paths.each { |path| expect_only_marker_queries(path) }

    sign_in administrator
    delete building_narrative_path(building, narrative)
    expect(response).to redirect_to(building_url)
    [person_url, building_url].each do |path|
      expect(Nokogiri::HTML(warm(path)).at_css(narrative_selector)).to be_nil
    end
    other_paths.each { |path| expect_only_marker_queries(path) }
  end

  it 'refreshes narrative names and household links after a Person change or deletion' do
    locality = track(create(:locality))
    person = track(create(:person, first_name: 'Clara', last_name: 'Bell'))
    peer = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    distant = track(create(:building, :reviewed, locality:, lat: 42.6, lon: -76.4))
    household = { locality:, building:, reviewed_at: Time.current, family_id: '19', dwelling_number: '4' }
    row = track(create(:census1910_record, **household, person:, line_number: 1))
    track(create(:census1910_record, **household, person: peer, line_number: 2, relation_to_head: 'Son'))
    narrative = track(create(:narrative, created_by: administrator, reviewed_at: Time.current,
                                         story: 'A household story', sources: 'Community archive',
                                         people: [person], buildings: [building]))
    person_url = person_path(person)
    peer_url = person_path(peer)
    building_url = building_path(building)
    distant_url = building_path(distant)
    warm(distant_url)
    narrative_link = "#narrative_#{narrative.id} a[href='#{person_url}']"
    household_link = ".person-census-entry details a[href='#{person_url}']"
    census_link = ".person-census-entry details a[href='#{polymorphic_path(row)}']"

    expect(Nokogiri::HTML(warm(building_url)).at_css(narrative_link).text).to eq('Clara Bell')
    person.update!(first_name: 'Claire')
    expect(Nokogiri::HTML(warm(building_url)).at_css(narrative_link).text).to eq('Claire Bell')
    expect(Nokogiri::HTML(warm(peer_url)).at_css(household_link)).to be_present
    expect_only_marker_queries(distant_url)

    sign_in administrator
    delete person_url
    expect(response).to redirect_to(people_path)
    expect(Nokogiri::HTML(warm(building_url)).at_css(narrative_link)).to be_nil
    peer_page = Nokogiri::HTML(warm(peer_url))
    expect(peer_page.at_css(household_link)).to be_nil
    expect(peer_page.at_css(census_link)).to be_present
    expect_only_marker_queries(distant_url)
  end

  it 'refreshes a household peer after the matching job links a Census record' do
    locality = track(create(:locality))
    match = track(create(:person, first_name: 'Clara', last_name: 'Bell', sex: 'F', birth_year: 1880))
    peer = track(create(:person))
    unrelated = track(create(:person))
    track(create(:census1900_record, locality:, person: match, age: 20))
    household = { locality:, reviewed_at: Time.current, family_id: '19', dwelling_number: '4' }
    track(create(:census1910_record, **household, person: peer, line_number: 1))
    row = track(create(:census1910_record, **household, first_name: 'Clara', last_name: 'Bell', sex: 'F',
                                          age: 30, line_number: 2, relation_to_head: 'Daughter'))
    peer_url = person_path(peer)
    unrelated_url = person_path(unrelated)
    match_link = ".person-census-entry details a[href='#{person_path(match)}']"
    census_link = ".person-census-entry details a[href='#{polymorphic_path(row)}']"

    expect(row.person_id).to be_nil
    initial_page = Nokogiri::HTML(warm(peer_url))
    expect(initial_page.at_css(census_link)).to be_present
    expect(initial_page.at_css(match_link)).to be_nil
    warm(unrelated_url)

    expect(MatchCensusToPersonRecordJob.perform_now(1910, row.id)).to eq(:linked)
    expect(row.reload.person).to eq(match)
    updated_page = Nokogiri::HTML(warm(peer_url))
    expect(updated_page.at_css(match_link)).to be_present
    expect(updated_page.at_css(census_link)).to be_nil
    expect_only_marker_queries(unrelated_url)
  end

  it 'refreshes a distant successor summary when its predecessor is renamed' do
    locality = track(create(:locality))
    parent = track(create(:building, :reviewed, locality:, name: 'Old Mill'))
    child = track(create(:building, :reviewed, locality:, parent:, hive_year: 1920, lat: 42.6, lon: -76.4))
    # With only one Census year populated, publication creates a Person after commit.
    row = track(create(:census1910_record, locality:, building: parent, reviewed_at: Time.current))
    track(Person.find(row.reload.person_id))

    expect(warm(building_path(child))).to include('predecessor called Old Mill')
    parent.update!(name: 'Orchard Mill')
    expect(warm(building_path(child))).to include('predecessor called Orchard Mill')
  end

  it 'refreshes the building address when only the short name starts matching Place' do
    locality = track(create(:locality, name: 'Town of Caroline', short_name: 'Caroline Town'))
    address = build(:address, house_number: '1', prefix: nil, name: 'Main', suffix: 'St', city: 'Caroline')
    building = track(create(:building, :reviewed, locality:, addresses: [address]))

    expect(warm(building_path(building))).to include('1 Main St, Caroline, Town of Caroline')
    locality.update!(short_name: 'Caroline')
    expect(warm(building_path(building))).to include('1 Main St Town of Caroline')
  end

  it 'refreshes locality labels only on pages that use them' do
    locality = track(create(:locality))
    other = track(create(:locality))
    building = track(create(:building, :reviewed, locality:))
    other_building = track(create(:building, :reviewed, locality: other))
    person = track(create(:person))
    other_person = track(create(:person))
    track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))
    track(create(:census1910_record, locality: other, person: other_person, building: other_building, reviewed_at: Time.current))

    expect(warm(person_path(person))).to include(locality.short_name)
    expect(warm(building_path(building))).to include(locality.name)
    unaffected = [person_path(other_person), building_path(other_building)]
    unaffected.each { |path| warm(path) }

    locality.update!(name: 'Town of Cedar Grove', short_name: 'Cedar Grove')
    expect(warm(person_path(person))).to include('Cedar Grove')
    expect(warm(building_path(building))).to include('Town of Cedar Grove')
    unaffected.each { |path| expect_only_marker_queries(path) }
  end

  it 'replaces the split link on both parent pages only when the new parent commits' do
    locality = track(create(:locality))
    old_parent = track(create(:building, :reviewed, locality:, lat: 42.42, lon: -76.49))
    new_parent = track(create(:building, :reviewed, locality:, lat: 42.45, lon: -76.49))
    child = track(create(:building, :reviewed, locality:, parent: old_parent, hive_year: 1920, lat: 42.48, lon: -76.49))
    old_url = building_path(old_parent)
    new_url = building_path(new_parent)
    split_link = "a[href='#{building_path(child)}']"

    expect(Nokogiri::HTML(warm(old_url)).at_css(split_link).text).to include('Split into')
    expect(Nokogiri::HTML(warm(new_url)).at_css(split_link)).to be_nil

    Building.transaction do
      child.update!(parent: new_parent)
      raise ActiveRecord::Rollback
    end
    expect(child.reload.parent).to eq(old_parent)
    [old_url, new_url].each { |path| expect_only_marker_queries(path) }

    child.update!(parent: new_parent)
    expect(Nokogiri::HTML(warm(old_url)).at_css(split_link)).to be_nil
    expect(Nokogiri::HTML(warm(new_url)).at_css(split_link).text).to include('Split into')
  end

  it 'refreshes the cached Person birthplace after a Census correction commits' do
    locality = track(create(:locality))
    person = track(create(:person))
    row = track(create(:census1910_record, locality:, person:, reviewed_at: Time.current, pob: 'New York'))
    path = person_path(person)
    birthplace = 'table[aria-label="Person details"] th:contains("Place of birth") + td'

    expect(person.reload).to have_attributes(pob: 'New York', is_pob_estimated: true)
    expect(Nokogiri::HTML(warm(path)).at_css(birthplace).text).to eq('New York')

    sign_in administrator
    patch polymorphic_path(row), params: { census_record: { pob: 'France' } }
    expect(response).to redirect_to(polymorphic_path(row))

    expect(row.reload.pob).to eq('France')
    expect(person.reload).to have_attributes(pob: 'France', is_pob_estimated: true)
    expect(Nokogiri::HTML(warm(path)).at_css(birthplace).text).to eq('France')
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
