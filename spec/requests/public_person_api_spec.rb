# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Person API v1', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(nil)
  end

  it 'returns the public representation with source links and shallow household relationships' do
    person = create(:person, notes: 'Private editor notes')
    relative = create(:person, sex: 'M', notes: 'Private relative notes')
    locality = create(:locality)
    person.names.create!(first_name: 'Mary', last_name: 'Jones')
    record = create(:census1910_record, locality:, person:, reviewed_at: Time.current,
                                        first_name: person.first_name, middle_name: person.middle_name,
                                        last_name: person.last_name, age: 15, pob: 'New York', relation_to_head: 'Daughter',
                                        street_name: 'Coddington', street_suffix: 'Rd', notes: 'Private census notes')
    fellow = create(:census1910_record, locality:, person: relative, reviewed_at: Time.current, sex: 'M',
                                        relation_to_head: 'Head')
    unreviewed = create(:census1910_record, locality:, person: create(:person), relation_to_head: 'Son')

    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    origin = request.base_url
    source = { 'year' => 1910, 'record_id' => record.id, 'url' => "#{origin}#{polymorphic_path(record)}" }
    fellow_source = { 'year' => 1910, 'record_id' => fellow.id, 'url' => "#{origin}#{polymorphic_path(fellow)}" }
    data = response.parsed_body
    expect(data.keys).to contain_exactly(
      'id', 'name', 'alternate_names', 'canonical_url', 'summary', 'summary_source_links', 'description', 'birth_year', 'death_year',
      'census_observations', 'source_links', 'relationships'
    )
    expect(data).to include('id' => person.id, 'name' => person.name, 'canonical_url' => "#{origin}#{person_path(person)}")
    expect(data['alternate_names']).to eq(['Mary Jones'])
    expect(data['summary']).to include('lived on Coddington Rd', "father was #{relative.name}")
    expect(data['summary_source_links']).to eq([
      source.merge('label' => '1910 census'),
      fellow_source.merge('label' => "1910: #{fellow.name}"),
    ])
    expect(data['census_observations']).to eq([
      record.slice(:id, :name, :year, :occupation, :race, :sex, :age, :relation_to_head, :pob).stringify_keys,
    ])
    expect(data['source_links']).to eq([source])
    expect(data['relationships']).to eq([
      { 'type' => 'census_household_member', 'person_id' => relative.id,
        'person_url' => "#{origin}#{person_path(relative)}", 'source_links' => [source, fellow_source] },
    ])
    expect(response.body).not_to include('Private', polymorphic_path(unreviewed))
  end

  it 'uses the caller’s census-year and record permissions' do
    person = create(:person)
    unreviewed = create(:census1910_record, person:, occupation: 'Carpenter')
    hidden = create(:census1930_record, person:, reviewed_at: Time.current, occupation: 'Banker')
    set_census_publication(1930, public: false, private: true)
    get api_v1_person_path(person, format: :json)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include(
      'summary' => nil, 'summary_source_links' => [], 'census_observations' => [], 'source_links' => [], 'relationships' => []
    )
    expect(response.body).not_to include(polymorphic_path(unreviewed), polymorphic_path(hidden))

    sign_in create(:administrator)
    get api_v1_person_path(person, format: :json)

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.parsed_body['source_links'].pluck('url')).to eq([
      "#{request.base_url}/census/us/1910/#{unreviewed.id}",
      "#{request.base_url}/census/us/1930/#{hidden.id}",
    ])

    put mask_user_path(create(:user))
    expect(response).to redirect_to(root_path)

    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['source_links'].pluck('url')).to eq(["#{request.base_url}/census/us/1930/#{hidden.id}"])
  end

  it 'exposes relationships only for unambiguous household members in the same ward' do
    person = create(:person)
    locality = create(:locality)
    published = { locality:, reviewed_at: Time.current }
    anchor = create(:census1910_record, **published, person:, ward: 1, family_id: 10, relation_to_head: 'Head')
    member = create(:census1910_record, **published, person: create(:person), ward: 1, family_id: 10,
                                       relation_to_head: 'Daughter')
    create(:census1910_record, **published, person: create(:person), ward: 2, family_id: 10, relation_to_head: 'Head')
    create(:census1910_record, **published, person:, ward: 1, family_id: 20, relation_to_head: 'Daughter')
    2.times do
      create(:census1910_record, **published, person: create(:person), ward: 1, family_id: 20, relation_to_head: 'Head')
    end

    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    sources = [anchor, member].map do |record|
      { 'year' => 1910, 'record_id' => record.id, 'url' => "#{request.base_url}/census/us/1910/#{record.id}" }
    end
    expect(response.parsed_body.fetch('relationships')).to eq([
      { 'type' => 'census_household_member', 'person_id' => member.person_id,
        'person_url' => "#{request.base_url}/people/#{member.person_id}", 'source_links' => sources },
    ])
  end

  it 'returns a JSON 404 for a missing person' do
    get api_v1_person_path(0)

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq('error' => 'not_found')
  end

  it 'returns a JSON 403 when the Person read ability is denied' do
    person = create(:person)
    ability = Ability.new(nil)
    ability.cannot(:read, Person)
    allow(Ability).to receive(:new).and_return(ability)

    get api_v1_person_path(person)

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to eq('error' => 'forbidden')
  end

  it 'does not route JSON writes' do
    %i[put patch delete].each do |method|
      expect { public_send(method, '/api/v1/people/1.json') }.to raise_error(ActionController::RoutingError)
    end
    expect { post '/api/v1/people.json' }.to raise_error(ActionController::RoutingError)
  end
end
