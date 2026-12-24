# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'
require Rails.root.join('db/migrate/20261224000000_retire_people_publication_settings')

RSpec.describe 'Public People after retiring installation settings', type: :request do
  self.use_transactional_tests = false

  let(:store) { ActiveSupport::Cache::MemoryStore.new }

  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    Dir.mktmpdir('hf-retired-people-settings') do |directory|
      @lookup_directory = Pathname.new(directory)
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  before do
    @records = []
    @group = SettingsGroup.create!(name: 'All People')
    %w[people_public people_private].each do |key|
      Setting.add(key, group: @group.name, type: :boolean, value: '0')
    end
    allow(SiteLookupCache).to receive(:directory).and_return(@lookup_directory)
    allow(Rails).to receive(:cache).and_return(store)
  end

  after do
    @records.reverse_each do |record|
      AuditLog.where(loggable: record).delete_all
      record.destroy!
    end
    if SettingsGroup.exists?(@group.id)
      @group.settings.destroy_all
      @group.destroy!
    end
    Current.reset
  end

  def track(record)
    @records << record
    record
  end

  def cache_status
    response.headers['X-HistoryForge-Detail-Cache']
  end

  it 'removes an empty legacy group and can run again' do
    migration = RetirePeoplePublicationSettings.new
    Setting.transaction { migration.up }

    expect(Setting.where(key: %w[people_public people_private])).to be_empty
    expect(SettingsGroup.exists?(@group.id)).to be(false)
    expect { migration.up }.not_to raise_error
  end

  it 'retires disabled settings on commit and serves public People without exposing private evidence' do
    Setting.add('unrelated_people_setting', group: @group.name, value: 'Keep')
    locality = track(create(:locality))
    person = track(create(:person, first_name: 'Mabel', last_name: 'Quillford'))
    other = track(create(:person, first_name: 'Mary', last_name: 'Quillford'))
    building = track(create(:building, :reviewed, locality:))
    visible = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))
    unavailable = track(create(:census1920_record, locality:, person:, reviewed_at: Time.current))
    author = track(create(:active_user))
    draft = track(Narrative.create!(created_by: author, people: [person], story: 'Unreviewed private story', sources: 'Archive'))
    private_year = Setting.find_by!(key: 'enabled_public_1920')
    prior_year_value = private_year.value
    private_year.update!(value: '0')

    paths = [person, building, visible].map { |record| polymorphic_path(record) }
    paths.each do |path|
      get path
      expect(cache_status).to eq('MISS')
      get path
      expect(cache_status).to eq('HIT')
    end
    Setting.load
    expect(Current.settings.values_at('people_public', 'people_private')).to eq([false, false])
    Setting.unload

    migration = RetirePeoplePublicationSettings.new
    Setting.transaction do
      migration.up
      expect(Setting.where(key: %w[people_public people_private])).to be_empty
      cached = SiteLookupCache.fetch(Setting::CACHE_KEY, restricted: true) { raise 'Expected the pre-commit snapshot' }
      expect(cached.values_at('people_public', 'people_private')).to eq([false, false])
    end
    Setting.load
    expect(Current.settings.keys).not_to include('people_public', 'people_private')
    expect(Current.settings['unrelated_people_setting']).to eq('Keep')
    Setting.unload

    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(cache_status).to eq('MISS')
      expect(response.parsed_body.at_css("#main-header a[href='#{people_path}']")).to be_present
    end
    expect(response.parsed_body.at_css("a[href='#{person_path(person)}']")).to be_present

    get search_people_path, params: { term: 'Quillford' }
    expect(response.parsed_body.pluck('url').map { |url| URI.parse(url).path }).to include(person_path(person))
    get grid_people_path(format: :json)
    expect(response.parsed_body.pluck('name').pluck('id')).to include(person.id)
    get next_person_path(person), params: {
      navigation: { results: '1', s: { names_last_name_eq: 'Quillford' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    }
    expect(response).to have_http_status(:see_other)
    expect(URI.parse(response.location).path).to eq(person_path(other))

    get person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(polymorphic_path(visible))
    expect(response.body).not_to include(polymorphic_path(unavailable), draft.story.to_plain_text)
    expect(response.parsed_body.at_css("a[href='#{edit_person_path(person)}']")).to be_nil
    get edit_person_path(person)
    expect(response).to redirect_to(root_path)

    get api_v1_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(polymorphic_path(visible))
    expect(response.body).not_to include(polymorphic_path(unavailable), draft.story.to_plain_text)
    get api_v1_people_path, params: { q: person.last_name }
    expect(response.parsed_body.fetch('items').pluck('id')).to include(person.id)
    shard = people_sitemap_path(shard: (person.id - 1) / People::Sitemap::SHARD_SIZE)
    get sitemap_path
    expect(response.body).to include(shard)
    get shard
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(person_path(person))
  ensure
    private_year&.update!(value: prior_year_value)
  end
end
