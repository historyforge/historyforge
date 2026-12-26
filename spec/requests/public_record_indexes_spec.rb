# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public record API indexes', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'public API rate limit'

  let(:buildings_url) { '/api/v1/buildings' }
  let(:people_url) { '/api/v1/people' }
  let(:locality) { create(:locality, name: 'Town of Ithaca') }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(nil)
  end

  it 'returns a shallow Building item with address, locality, and separate HTML and API links' do
    primary = address('16', 'Oak', is_primary: true, year: 1930)
    dwelling = create(:building, :reviewed, name: 'Cedar House', locality:, addresses: [primary], notes: 'Private notes')

    get "#{buildings_url}.json"

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    expect(response.parsed_body).to eq(
      'items' => [
        {
          'id' => dwelling.id,
          'name' => dwelling.name,
          'canonical_url' => "#{request.base_url}#{building_path(dwelling)}",
          'detail_url' => "#{request.base_url}#{api_v1_building_path(dwelling)}",
          'primary_address' => { 'street_address' => '16 Oak St', 'place' => 'Ithaca', 'postal_code' => '14850', 'as_of_year' => 1930 },
          'locality' => { 'id' => locality.id, 'name' => locality.name },
        },
      ],
      'next_cursor' => nil,
    )
  end

  it 'returns a shallow Person item with the same public years as the detail representation' do
    person = create(
      :person, first_name: 'Mary', last_name: 'Jones', birth_year: 1860, is_birth_year_estimated: true,
      death_year: 1930, is_death_year_estimated: false, notes: 'Private notes',
    )

    get "#{people_url}.json"

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    expect(response.parsed_body).to eq(
      'items' => [
        {
          'id' => person.id,
          'name' => person.name,
          'canonical_url' => "#{request.base_url}#{person_path(person)}",
          'detail_url' => "#{request.base_url}#{api_v1_person_path(person)}",
          'birth_year' => nil,
          'death_year' => 1930,
        },
      ],
      'next_cursor' => nil,
    )
  end

  it 'uses the configured canonical origin for both item URLs on both collections' do
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://canonical.example:8443')
    dwelling = create(:building, :reviewed)
    person = create(:person)
    origin = 'https://canonical.example:8443'
    [
      [buildings_url, building_path(dwelling), api_v1_building_path(dwelling)],
      [people_url, person_path(person), api_v1_person_path(person)],
    ].each do |path, canonical_path, detail_path|
      get path

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('items').sole).to include(
        'canonical_url' => "#{origin}#{canonical_path}",
        'detail_url' => "#{origin}#{detail_path}",
      )
    end
  end

  it 'matches Building names and current and historical addresses by a literal case-insensitive query' do
    elsewhere = create(:locality)
    by_name = create(:building, :reviewed, name: 'Oak_% Hall', locality:)
    by_address = create(
      :building, :reviewed, name: 'School', locality:,
      addresses: [address('11', 'Oak_%', is_primary: true), address('10', 'Oak_%', year: 1890)],
    )
    by_historical_address = create(
      :building, :reviewed, name: 'Depot', locality:,
      addresses: [address('12', 'Main', is_primary: true), address('10', 'Oak_%', year: 1880)],
    )
    create(:building, :reviewed, name: 'OakX% Hall', locality:)
    create(:building, :reviewed, name: 'Oak_Annex', locality:)
    create(:building, :reviewed, name: 'Oak_% Annex', locality: elsewhere)

    get buildings_url, params: { q: '  OaK_%  ', locality_id: locality.id }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([by_name.id, by_address.id, by_historical_address.id])
    expect(response.parsed_body['next_cursor']).to be_nil

    get buildings_url, params: { q: '11 oak_% st' }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([by_address.id])
  end

  it 'matches both Person names once and filters by the Person’s associated localities' do
    elsewhere = create(:locality)
    primary = create(:person, first_name: 'Mary', last_name: 'Stone_%', localities: [locality, elsewhere])
    primary.names.create!(first_name: 'May', last_name: 'Stone_%')
    alternate = create(:person, first_name: 'Margaret', last_name: 'Miller', localities: [locality])
    alternate.names.create!(first_name: 'Maggie', last_name: 'Stone_%')
    create(:person, first_name: 'George', last_name: 'Stonewall', localities: [locality])
    create(:person, first_name: 'Jane', last_name: 'Stone_%', localities: [elsewhere])
    create(:person, first_name: 'John', last_name: 'Stone_%')

    get people_url, params: { q: '  sToNe_%  ', locality_id: locality.id }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([primary.id, alternate.id])
    expect(response.parsed_body['next_cursor']).to be_nil
  end

  it 'matches full and short preferred and alternate Person names without adding name rows' do
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell')
    alternate = person.names.create!(first_name: 'Bess', middle_name: 'Anne', last_name: 'Stone_%')
    name_ids = person.names.ids

    ['Blanche Stillwell', 'Blanche I Stillwell', 'bess stone_%', 'Bess Anne Stone_%', 'ess Stone_%'].each do |query|
      get people_url, params: { q: query }

      expect(response).to have_http_status(:ok)
      expect(item_ids).to eq([person.id]), "expected #{query.inspect} to match once, got #{item_ids.inspect}"
    end

    ['Blanche X Stillwell', 'Bess StoneX%', 'Blanche Stone_%'].each do |query|
      get people_url, params: { q: query }

      expect(response).to have_http_status(:ok)
      expect(item_ids).to be_empty
    end

    expect(person.names.reload.ids).to eq(name_ids)
    expect(alternate.reload.middle_name).to eq('Anne')
  end

  it 'uses ascending ID keyset pagination with the same filters and a changeable page size' do
    elsewhere = create(:locality)
    first = create(:building, :reviewed, name: 'Cedar Z', locality:)
    create(:building, :reviewed, name: 'Cedar outside the locality', locality: elsewhere)
    second = create(:building, :reviewed, name: 'Cedar A', locality:)
    create(:building, :reviewed, name: 'Pine House', locality:)
    third = create(:building, :reviewed, name: 'Cedar B', locality:)
    filters = { q: 'cedar', locality_id: locality.id }

    get buildings_url, params: filters.merge(limit: 1)

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([first.id])
    cursor = response.parsed_body.fetch('next_cursor')
    expect(cursor).to be_present
    first.destroy!

    get buildings_url, params: filters.merge(q: '  CEDAR  ', limit: 2, cursor:)

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([second.id, third.id])
    expect(response.parsed_body['next_cursor']).to be_nil

    get buildings_url, params: filters.merge(q: 'unmatched entry')

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq('items' => [], 'next_cursor' => nil)
  end

  it 'defaults to 50 items and accepts a limit of 100 with a cursor for the next item' do
    rows = 101.times.map { |index| { first_name: 'Mary', last_name: "Stone #{index}", sex: 'F' } }
    ids = Person.insert_all!(rows, returning: %w[id]).rows.flatten.sort

    get people_url

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq(ids.take(50))
    expect(response.parsed_body['next_cursor']).to be_present

    get people_url, params: { limit: 100 }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq(ids.take(100))
    cursor = response.parsed_body.fetch('next_cursor')
    expect(cursor).to be_present

    get people_url, params: { cursor: }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq(ids.last(1))
    expect(response.parsed_body['next_cursor']).to be_nil
  end

  it 'rejects unsigned, tampered, or mismatched cursors' do
    create_list(:building, 2, :reviewed, name: 'Cedar House', locality:)
    sign_in create(:active_user)
    filters = { q: 'cedar', locality_id: locality.id, limit: 1 }
    get buildings_url, params: filters
    expect(response).to have_http_status(:ok)
    cursor = response.parsed_body.fetch('next_cursor')
    expect(cursor).to be_present

    cases = [
      [buildings_url, filters.merge(cursor: 'invalid')],
      [buildings_url, filters.merge(cursor: "#{cursor}tampered")],
      [buildings_url, filters.merge(cursor:, q: 'oak')],
      [buildings_url, filters.except(:locality_id).merge(cursor:)],
      [people_url, filters.merge(cursor:)],
    ]
    cases.each do |path, params|
      get path, params: params
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq('error' => 'invalid_cursor')
      expect(response.headers['Cache-Control']).to include('no-store')
    end
  end

  it 'rejects unsupported and invalid query parameters with JSON errors' do
    sign_in create(:active_user)
    [
      { page: 1 }, { sort: 'name' }, { limit: 0 }, { limit: 101 }, { limit: '2.5' },
      { limit: [2] }, { locality_id: 0 }, { locality_id: '-1' }, { locality_id: '1.5' },
      { q: '长' * 101 }, { q: ['Cedar'] },
    ].each do |params|
      get buildings_url, params: params
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq('error' => 'invalid_query')
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    get people_url, params: { unexpected: 1 }
    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body).to eq('error' => 'invalid_query')
  end

  it 'accepts a query up to 100 characters' do
    get buildings_url, params: { q: '长' * 100 }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq('items' => [], 'next_cursor' => nil)
  end

  it 'does not route collection writes' do
    [buildings_url, people_url].each do |path|
      expect { post "#{path}.json" }.to raise_error(ActionController::RoutingError)
    end
  end

  it 'applies the Building read ability before counting or paging visible items' do
    author = create(:active_user)
    own_draft = create(:building, created_by: author)
    visible = create(:building, :reviewed)
    create(:building, created_by: create(:active_user))

    get buildings_url, params: { limit: 1 }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([visible.id])
    expect(response.parsed_body['next_cursor']).to be_nil

    sign_in author
    get buildings_url

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([own_draft.id, visible.id])
    expect(response.headers['Cache-Control']).to include('no-store')
  end

  it 'omits People the caller is denied permission to read' do
    visible, hidden = create_list(:person, 2)
    ability = Ability.new(nil)
    ability.cannot(:read, Person, id: hidden.id)
    allow(Ability).to receive(:new).and_return(ability)

    get people_url, params: { limit: 1 }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([visible.id])
    expect(response.parsed_body['next_cursor']).to be_nil
  end

  it 'enforces one quota for collection GET and HEAD and detail requests', :public_api_rate_limit do
    client = public_api_client
    exhaust_public_api_quota(client, api_v1_person_path(create(:person)), last_path: buildings_url, last_method: :head)

    client.get(buildings_url)
    expect(client.response).to have_http_status(:too_many_requests)
    expect(client.response.parsed_body).to eq('error' => 'rate_limit_exceeded')
    expect(client.response.headers['Retry-After']).to eq('60')
    expect(client.response.headers['Cache-Control']).to include('no-store')

    client.head("#{people_url}.json")
    expect(client.response).to have_http_status(:too_many_requests)
    expect(client.response.body).to be_empty
  end

  it 'allows GET and HEAD from an exact configured CORS origin without allowing credentials' do
    origin = 'https://kiosk.example.test'
    client = cors_client(origin)
    [buildings_url, people_url].each do |path|
      [path, "#{path}.json"].each do |suffix_path|
        client.get(suffix_path, headers: { 'Origin' => origin })
        expect(client.response).to have_http_status(:ok)
        expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
        expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil
      end

      client.head(path, headers: { 'Origin' => origin })
      expect(client.response).to have_http_status(:ok)
      expect(client.response.body).to be_empty
      expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)

      client.get(path, headers: { 'Origin' => "#{origin}.other.test" })
      expect(client.response).to have_http_status(:ok)
      expect(client.response.headers['Access-Control-Allow-Origin']).to be_nil
    end
  end

  it 'answers read-only collection CORS preflight without charging the quota', :public_api_rate_limit do
    origin = 'https://kiosk.example.test'
    client = cors_client(origin)
    headers = { 'Origin' => origin, 'Access-Control-Request-Headers' => 'Content-Type' }
    client.remote_addr = '198.51.100.24'

    ["#{buildings_url}.json", people_url].each do |path|
      client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'GET'))
      expect(client.response).to have_http_status(:ok)
      expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
      expect(client.response.headers['Access-Control-Allow-Methods'].split(/,\s*/)).to contain_exactly('GET', 'HEAD')
      expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil

      client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'POST'))
      expect(client.response.headers['Access-Control-Allow-Origin']).to be_nil
    end
    expect(@public_api_counter_keys).to be_empty
  end

  def item_ids
    response.parsed_body.fetch('items').pluck('id')
  end

  def address(house_number, name, is_primary: false, year: nil)
    build(:address, house_number:, prefix: nil, name:, suffix: 'St', city: 'Ithaca', postal_code: '14850', is_primary:, year:)
  end

  def cors_client(origin)
    middleware = ActionDispatch::MiddlewareStack.new
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('API_CORS_ORIGINS', '').and_return(origin)
    allow(Rails.application.config).to receive(:middleware).and_return(middleware)
    load Rails.root.join('config/initializers/cors.rb')
    ActionDispatch::Integration::Session.new(middleware.build(Rails.application))
  end
end
