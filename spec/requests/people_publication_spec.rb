# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'People publication', type: :request do
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:person) { create(:person, first_name: 'Mabel', last_name: 'Quillford') }
  let(:administrator) { create(:administrator) }
  let(:member) { create(:active_user) }
  let(:guest) { open_session }
  let(:signed_in) { open_session }

  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    Dir.mktmpdir('hf-people-publication') do |directory|
      @lookup_directory = Pathname.new(directory)
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  before do
    allow(SiteLookupCache).to receive(:directory).and_return(@lookup_directory)
    allow(Rails).to receive(:cache).and_return(store)
    @original_settings = %w[people_public people_private].index_with do |key|
      Setting.find_by!(key:).value
    end
    @created_records = [person, administrator, member]
    sign_in member
    signed_in.get root_path
  end

  after do
    @original_settings.each { |key, value| Setting.find_by!(key:).update!(value:) }
    @created_records.reverse_each(&:destroy!)
    Current.reset
  end

  def publish(publicly:, privately:)
    settings = { 'people_public' => publicly, 'people_private' => privately }
    rows = Setting.where(key: settings.keys)
    sign_in administrator
    post settings_path(group_id: rows.first.group.id), params: {
      settings: rows.to_h { |row| [row.id.to_s, { value: settings.fetch(row.key) ? '1' : '0' }] }
    }
    expect(response).to have_http_status(:found)
    expect(rows.reload.to_h { |row| [row.key, row.cast_value] }).to eq(settings)
  end

  def expect_denied(client)
    expect(client.response).to have_http_status(:found)
    expect(client.response.location).to eq("http://www.example.com#{root_path}")
    expect(client.response.headers['Cache-Control']).to include('no-store')
    expect(client.response.headers['X-HistoryForge-Detail-Cache']).not_to eq('HIT')
    expect(client.response.body).not_to include(person.name)
  end

  def expect_visibility(client, visible:)
    client.get people_path
    if visible
      expect(client.response).to have_http_status(:ok)
      expect(client.response.parsed_body.at_css("#main-header a[href='#{people_path}']")).to be_present
    else
      expect_denied(client)
      client.get root_path
      expect(client.response.parsed_body.at_css("#main-header a[href='#{people_path}']")).to be_nil
    end

    client.get person_path(person)
    if visible
      expect(client.response).to have_http_status(:ok)
      expect(client.response.parsed_body.at_css('h1').text).to eq(person.name)
    else
      expect_denied(client)
    end

    client.head person_path(person)
    if visible
      expect(client.response).to have_http_status(:ok)
    else
      expect_denied(client)
    end
    expect(client.response.body).to be_empty
  end

  it 'enforces each publication setting for separate guest and signed-in visitors' do
    publish(publicly: true, privately: true)
    expect_visibility(guest, visible: true)
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
    expect_visibility(signed_in, visible: true)

    publish(publicly: false, privately: true)
    expect_visibility(guest, visible: false)
    expect_visibility(signed_in, visible: true)
    signed_in.get grid_people_path(format: :json)
    expect(signed_in.response).to have_http_status(:ok)
    expect(signed_in.response.parsed_body.pluck('name').pluck('id')).to include(person.id)
    signed_in.get forge_person_path(person)
    expect(signed_in.response).to have_http_status(:ok)
    expect(signed_in.response.body).to include(person.name)

    publish(publicly: false, privately: false)
    expect_visibility(guest, visible: false)
    expect_visibility(signed_in, visible: false)

    publish(publicly: true, privately: false)
    expect_visibility(guest, visible: true)
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
    expect_visibility(signed_in, visible: true)
  end

  it 'denies cached HTML that matches the current generation while People is disabled' do
    publish(publicly: false, privately: false)
    Setting.load
    context = ['http://www.example.com', '', I18n.locale, ENV['BASE_URL']]
    entry = People::DetailPageCache.capture(id: person.id, context:)
    html = '<html>Previously rendered Person content</html>'
    expect(entry.write(html)).to be(true)
    expect(entry.read).to eq(html)
    Setting.unload

    allow(People::BuildDetailPage).to receive(:call).and_call_original
    allow(store).to receive(:read).and_call_original

    guest.get person_path(person)
    expect_denied(guest)
    expect(guest.response.body).not_to include('Previously rendered Person content')
    guest.head person_path(person)
    expect_denied(guest)
    expect(guest.response.body).to be_empty
    expect(People::BuildDetailPage).not_to have_received(:call)
    expect(store).not_to have_received(:read).with(
      satisfy { |key| Array(key).include?('html') }, any_args
    )
  ensure
    Setting.unload
  end

  it 'guards search, navigation, export, and Forge endpoints before reading People' do
    publish(publicly: false, privately: false)
    allow(Person).to receive(:find).and_call_original
    allow(PersonSearch).to receive(:generate).and_call_original

    paths = [
      grid_people_path(format: :json),
      advanced_search_filters_people_path(format: :json),
      autocomplete_people_path(term: 'Quillford'),
      search_people_path(term: 'Quillford'),
      people_path(format: :csv),
      previous_person_path(person), return_to_search_person_path(person), next_person_path(person),
      forge_person_path(person),
    ]
    [guest, signed_in].each do |client|
      paths.each do |path|
        client.get path
        expect_denied(client)
      end

      client.post download_people_csv_path
      expect_denied(client)
      client.post columns_people_path
      expect_denied(client)
    end
    expect(Person).not_to have_received(:find)
    expect(PersonSearch).not_to have_received(:generate)
  end
end
