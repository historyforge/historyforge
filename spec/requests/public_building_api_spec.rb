# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Building API v1', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings
  include_context 'public API rate limit'

  let(:building) { create(:building, :reviewed, name: 'Cedar House', notes: 'Private building notes') }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(nil)
  end

  it 'returns the public building representation with absolute evidence links' do
    # Publishing a row in a single-year installation automatically creates a Person.
    # A second populated year exercises the valid unlinked case.
    create(:census1900_record, locality: building.locality)
    row = census_row(1910, street_house_number: '115', street_name: 'Mechanic', street_suffix: 'St')

    get api_v1_building_path(building)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    canonical_url = "#{request.base_url}#{building_path(building)}"
    data = response.parsed_body
    expect(data).to include('id' => building.id, 'name' => 'Cedar House', 'canonical_url' => canonical_url)
    expect(data['summary_source_links']).to include(
      { 'label' => '1910 census', 'url' => "#{canonical_url}#building-census-1910" },
    )
    expect(data['census_observations']).to eq([
      { 'year' => 1910, 'record_id' => row.id, 'source_url' => "#{request.base_url}#{polymorphic_path(row)}",
        'origin_building_id' => building.id, 'recorded_address' => '115 Mechanic St', 'person_url' => nil },
    ])
    expect(response.body).not_to include('Private building notes')
  end

  it 'uses the caller’s record and census-year permissions, withholding signed-in responses from caches' do
    set_census_publication(1910, public: true, private: false)
    set_census_publication(1920, public: false, private: true)
    set_census_publication(1930, public: false, private: false)
    public_row = census_row(1910)
    draft_row = census_row(1910, reviewed_at: nil)
    private_row = census_row(1920)
    disabled_row = census_row(1930)
    path = "/api/v1/buildings/#{building.id}.json"

    get path

    expect(response).to have_http_status(:ok)
    expect(observation_keys).to eq([[1910, public_row.id]])

    reader = create(:active_user)
    sign_in reader
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(observation_keys).to eq([[1910, public_row.id], [1920, private_row.id]])
    private_url = response.parsed_body.fetch('census_observations').last.fetch('source_url')
    expect(URI.parse(private_url).path).to eq(polymorphic_path(private_row))
    get URI.parse(private_url).request_uri
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('h1').text).to include(private_row.first_name)

    sign_out reader
    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(observation_keys).to eq([[1910, public_row.id], [1910, draft_row.id], [1920, private_row.id]])

    get polymorphic_path(disabled_row)
    expect(response).to redirect_to(root_path)
  end

  it 'links readable People in public census observations' do
    person = create(:person)
    row = census_row(1910, person:)
    path = api_v1_building_path(building)

    get path

    expect(response).to have_http_status(:ok)
    observation = response.parsed_body.fetch('census_observations').sole
    expect(observation).to include(
      'source_url' => "#{request.base_url}#{polymorphic_path(row)}",
      'person_url' => "#{request.base_url}#{person_path(person)}",
    )

    ability = Ability.new(nil)
    ability.cannot(:read, Person, id: person.id)
    allow(Ability).to receive(:new).with(nil).and_return(ability)
    get path
    expect(response.parsed_body.fetch('census_observations')).to eq([observation.merge('person_url' => nil)])
  end

  it 'returns a JSON 403 for an unreviewed building unless the caller can read it' do
    author = create(:active_user)
    draft = create(:building, created_by: author)
    path = api_v1_building_path(draft)

    get path

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to eq('error' => 'forbidden')

    sign_in create(:active_user)
    get path

    expect(response).to have_http_status(:forbidden)
    expect(response.headers['Cache-Control']).to include('no-store')

    sign_in author
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.parsed_body['id']).to eq(draft.id)
  end

  it 'returns a JSON 404 for a missing numeric ID' do
    get api_v1_building_path(0)

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq('error' => 'not_found')
  end

  it 'does not route nonnumeric IDs or writes' do
    expect { get '/api/v1/buildings/lookup.json' }.to raise_error(ActionController::RoutingError)
    %i[put patch delete].each do |method|
      expect { public_send(method, '/api/v1/buildings/1.json') }.to raise_error(ActionController::RoutingError)
    end
    expect { post '/api/v1/buildings.json' }.to raise_error(ActionController::RoutingError)
  end

  it 'shares one public API quota per client across Person and Building until the window expires',
     :public_api_rate_limit do
    client = public_api_client
    path = api_v1_building_path(building)
    exhaust_public_api_quota(client, api_v1_person_path(create(:person)), last_path: path)

    client.get(path)
    expect(client.response).to have_http_status(:too_many_requests)
    expect(client.response.parsed_body).to eq('error' => 'rate_limit_exceeded')
    expect(client.response.headers['Retry-After']).to eq('60')
    expect(client.response.headers['Cache-Control']).to include('no-store')

    other_client = public_api_client(ip: '198.51.100.25')
    other_client.get(path)
    expect(other_client.response).to have_http_status(:ok)

    travel(PublicApiRateLimit::WINDOW + 1.second) do
      client.get(path)
      expect(client.response).to have_http_status(:ok)
    end
  end

  it 'allows credential-free requests from the exact configured origin on both public API routes' do
    origin = 'https://kiosk.example.test'
    client = cors_client(origin)
    paths = [
      api_v1_building_path(building),
      "/api/v1/buildings/#{building.id}.json",
      "/api/v1/people/#{create(:person).id}.json",
    ]

    paths.each do |path|
      client.get(path, headers: { 'Origin' => origin })
      expect(client.response).to have_http_status(:ok)
      expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
      expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil
    end

    client.head(paths.first, headers: { 'Origin' => origin })
    expect(client.response).to have_http_status(:ok)
    expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
    expect(client.response.body).to be_empty

    client.get(paths.first, headers: { 'Origin' => "#{origin}.other.test" })
    expect(client.response).to have_http_status(:ok)
    expect(client.response.headers['Access-Control-Allow-Origin']).to be_nil
  end

  it 'answers read-only CORS preflight without charging the public API quota', :public_api_rate_limit do
    origin = 'https://kiosk.example.test'
    client = cors_client(origin)
    path = "/api/v1/buildings/#{building.id}.json"
    headers = { 'Origin' => origin, 'Access-Control-Request-Headers' => 'Content-Type' }
    client.remote_addr = '198.51.100.24'

    client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'GET'))

    expect(client.response).to have_http_status(:ok)
    expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
    expect(client.response.headers['Access-Control-Allow-Methods'].split(/,\s*/)).to contain_exactly('GET', 'HEAD')
    expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil

    client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'PATCH'))
    expect(client.response.headers['Access-Control-Allow-Origin']).to be_nil
    expect(@public_api_counter_keys).to be_empty
  end

  def census_row(year, reviewed_at: Time.current, **attributes)
    create(:"census#{year}_record", building:, locality: building.locality, reviewed_at:, **attributes)
  end

  def observation_keys
    response.parsed_body.fetch('census_observations').pluck('year', 'record_id')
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
