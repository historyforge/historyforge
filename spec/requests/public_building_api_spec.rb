# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Building API v1', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:building) { create(:building, :reviewed, name: 'Cedar House', notes: 'Private building notes') }

  before do
    allow(People::PublicUrlOptions).to receive(:call).and_return({})
    allow(CensusRecords::OnlyOneCensusYear).to receive(:call).and_return(false)
    allow(Setting).to receive(:can_people_public?).and_return(true)
    allow(Setting).to receive(:can_view_public?).and_return(false)
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
  end

  it 'returns the public building representation with absolute evidence links' do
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
    public_row = census_row(1910)
    draft_row = census_row(1910, reviewed_at: nil)
    private_row = census_row(1920)
    allow(Setting).to receive(:can_view_private?).and_return(false)
    allow(Setting).to receive(:can_view_private?).with(1920).and_return(true)
    path = "/api/v1/buildings/#{building.id}.json"

    get path

    expect(response).to have_http_status(:ok)
    expect(observation_keys).to eq([[1910, public_row.id]])

    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(observation_keys).to eq([[1910, public_row.id], [1910, draft_row.id], [1920, private_row.id]])
  end

  it 'keeps the building and census source available when People links are hidden' do
    person = create(:person)
    row = census_row(1910)
    row.update_columns(person_id: person.id)
    allow(Setting).to receive(:can_people_public?).and_return(false)
    allow(Setting).to receive(:can_people_private?).and_return(true)
    path = api_v1_building_path(building)

    get path

    expect(response).to have_http_status(:ok)
    observation = response.parsed_body.fetch('census_observations').sole
    expect(observation).to include(
      'source_url' => "#{request.base_url}#{polymorphic_path(row)}", 'person_url' => nil,
    )

    sign_in create(:active_user)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('census_observations')).to eq(
      [observation.merge('person_url' => "#{request.base_url}#{person_path(person)}")],
    )

    allow(Setting).to receive(:can_people_private?).and_return(false)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('census_observations')).to eq([observation])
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

  it 'enforces one public API quota across Person and Building requests from the same IP' do
    limit = PublicApiRateLimit::REQUESTS_PER_MINUTE
    skip 'public API rate limiting is disabled' unless limit.positive?

    counts = Hash.new(limit - 1)
    allow(PublicApiRateLimit::STORE).to receive(:increment) do |key, amount, **|
      counts[key] += amount
    end

    get api_v1_person_path(create(:person))
    expect(response).to have_http_status(:ok)

    get api_v1_building_path(building)
    expect(response).to have_http_status(:too_many_requests)
    expect(response.parsed_body).to eq('error' => 'rate_limit_exceeded')
    expect(response.headers['Retry-After']).to eq('60')
    expect(response.headers['Cache-Control']).to include('no-store')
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

  it 'answers read-only CORS preflight without charging the public API quota' do
    origin = 'https://kiosk.example.test'
    client = cors_client(origin)
    path = "/api/v1/buildings/#{building.id}.json"
    headers = { 'Origin' => origin, 'Access-Control-Request-Headers' => 'Content-Type' }
    expect(PublicApiRateLimit::STORE).not_to receive(:increment)

    client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'GET'))

    expect(client.response).to have_http_status(:ok)
    expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
    expect(client.response.headers['Access-Control-Allow-Methods'].split(/,\s*/)).to contain_exactly('GET', 'HEAD')
    expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil

    client.options(path, headers: headers.merge('Access-Control-Request-Method' => 'PATCH'))
    expect(client.response.headers['Access-Control-Allow-Origin']).to be_nil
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
