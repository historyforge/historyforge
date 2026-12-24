# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Retired People settings', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:public_flag) { Setting.find_by!(key: 'people_public') }
  let(:private_flag) { Setting.find_by!(key: 'people_private') }
  let(:group) { public_flag.group }

  before do
    public_flag.update!(value: '0')
    private_flag.update!(value: '1')
  end

  it 'hides a group containing only retired settings, including on a direct visit' do
    sign_in create(:administrator)
    get settings_path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css("a[href='#{settings_path(group_id: group.id)}']")).to be_nil

    get settings_path(group_id: group.id)
    expect(response).to redirect_to(settings_path)
  end

  it 'keeps unrelated settings editable without overwriting retired values from a stale form' do
    sign_in create(:administrator)
    Setting.add('unrelated_people_setting', group: group.name, value: 'Keep')
    other = group.settings.find_by!(key: 'unrelated_people_setting')
    path = settings_path(group_id: group.id)
    get settings_path
    expect(response.parsed_body.at_css("a[href='#{path}']")).to be_present
    get path
    expect(response.parsed_body.css('[name^="settings["]').map { |field| field['name'] })
      .to eq(["settings[#{other.id}][value]"])

    post path, params: { settings: {
      public_flag.id => { value: '1' }, private_flag.id => { value: '0' }, other.id => { value: 'Updated' }
    } }
    expect(response).to redirect_to(path)
    expect([public_flag, private_flag, other].map { |setting| setting.reload.value }).to eq(%w[0 1 Updated])
  end

  it 'serves public People with both flags off without exposing private evidence' do
    private_flag.update!(value: '0')
    Setting.find_by!(key: 'enabled_public_1920').update!(value: '0')
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    locality = create(:locality)
    person = create(:person, first_name: 'Mabel', last_name: 'Quillford')
    other = create(:person, first_name: 'Mary', last_name: 'Quillford')
    building = create(:building, :reviewed, locality:)
    visible = create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current)
    unavailable = create(:census1920_record, locality:, person:, reviewed_at: Time.current)
    author = create(:active_user)
    draft = Narrative.create!(created_by: author, people: [person], story: 'Unreviewed private story', sources: 'Archive')
    [person, building, visible].each do |record|
      path = polymorphic_path(record)
      get path
      expect(response.headers['X-HistoryForge-Detail-Cache']).to eq('MISS')
      get path
      expect(response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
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
    ENV['HF_ACTION_CACHE'] = previous
  end
end
