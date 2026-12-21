# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Census Record API', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:locality) { create(:locality) }
  let(:collection) { api_v1_census_records_path(jurisdiction: 'us', year: 1910) }

  before do
    allow(Setting).to receive(:can_view_public?).and_return(false)
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Setting).to receive(:can_view_private?).and_return(false)
    allow(Setting).to receive(:can_view_private?).with(1920).and_return(true)
    allow(People::PublicUrlOptions).to receive(:call).and_return({})
  end

  it 'lists reviewed records and links to their JSON details' do
    record = resident

    get "#{collection}.json"

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    path = api_v1_census_record_path(jurisdiction: 'us', year: 1910, id: record.id)
    expect(response.parsed_body).to include(
      'items' => [a_hash_including('id' => record.id, 'detail_url' => "#{request.base_url}#{path}")],
      'next_cursor' => nil
    )

    get path

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('id' => record.id)
  end

  it 'uses the same reviewed public corpus for signed-in administrators' do
    draft = resident(reviewed_at: nil)
    visible = resident
    sign_in create(:administrator)

    get collection, params: { limit: 1 }

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([visible.id])
    expect(response.parsed_body['next_cursor']).to be_nil
    expect(response.headers['Cache-Control']).to include('no-store')

    get detail_path(year: 1910, id: visible.id)
    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')

    [
      detail_path(year: 1910, id: draft.id),
      detail_path(year: 1910, id: visible.id + 10_000),
      api_v1_census_records_path(jurisdiction: 'us-ny', year: 1910)
    ].each do |path|
      get path

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq('error' => 'not_found')
      expect(response.headers['Cache-Control']).to include('no-store')
    end
  end

  it 'denies access to private and disabled censuses even when signed in' do
    private_record = create(:census1920_record, locality:, reviewed_at: Time.current)
    sign_in create(:administrator)

    [
      detail_path(year: 1920, id: private_record.id),
      api_v1_census_records_path(jurisdiction: 'us', year: 1920),
      api_v1_census_records_path(jurisdiction: 'us', year: 1930)
    ].each do |path|
      get path

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq('error' => 'forbidden')
      expect(response.headers['Cache-Control']).to include('no-store')
    end
  end

  it 'uses literal, case-insensitive name matching and pages filtered rows in ID order' do
    first = resident(last_name: 'Stone_%')
    resident(last_name: 'Stonewall')
    resident(last_name: 'Stone_%', locality: create(:locality))
    second = resident(last_name: 'Stone_%')
    filters = { q: '  sToNe_%  ', locality_id: locality.id, limit: 1 }

    get collection, params: filters

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([first.id])
    cursor = response.parsed_body.fetch('next_cursor')
    expect(cursor).to be_present

    get collection, params: filters.merge(cursor:)

    expect(response).to have_http_status(:ok)
    expect(item_ids).to eq([second.id])
    expect(response.parsed_body['next_cursor']).to be_nil

    allow(Setting).to receive(:can_view_public?).with(1920).and_return(true)
    get api_v1_census_records_path(jurisdiction: 'us', year: 1920), params: filters.merge(cursor:)

    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body).to eq('error' => 'invalid_cursor')
  end

  it 'rejects unsupported collection parameters and write requests' do
    get collection, params: { page: 2 }

    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body).to eq('error' => 'invalid_query')
    post collection
    expect(response).to have_http_status(:not_found)
  end

  it 'preloads locality for a page without loading any linked entities' do
    5.times { resident(locality: create(:locality)) }
    queries = []
    capture = ->(event) { queries << event.payload[:sql] unless event.payload[:cached] }
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { get collection }

    expect(response).to have_http_status(:ok)
    expect(item_ids.size).to eq(5)
    expect(queries.grep(/FROM "localities"/).size).to eq(1)
    expect(queries.grep(/FROM "census_1910_records"/).size).to eq(1)
    expect(queries.grep(/FROM "(?:people|buildings)"/)).to be_empty
  end

  it 'shares the v1 quota across census and other detail and collection requests' do
    limit = PublicApiRateLimit::REQUESTS_PER_MINUTE
    skip 'public API rate limiting is disabled' unless limit.positive?

    record = resident
    counts = Hash.new(limit - 1)
    allow(PublicApiRateLimit::STORE).to receive(:increment) do |key, amount, **|
      counts[key] += amount
    end

    get detail_path(year: 1910, id: record.id)
    expect(response).to have_http_status(:ok)

    get api_v1_buildings_path
    expect(response).to have_http_status(:too_many_requests)

    head collection
    expect(response).to have_http_status(:too_many_requests)
    expect(response.body).to be_empty
  end

  it 'permits credential-free CORS for census collection and detail with the JSON suffix' do
    origin = 'https://kiosk.example.test'
    middleware = ActionDispatch::MiddlewareStack.new
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('API_CORS_ORIGINS', '').and_return(origin)
    allow(Rails.application.config).to receive(:middleware).and_return(middleware)
    load Rails.root.join('config/initializers/cors.rb')
    client = ActionDispatch::Integration::Session.new(middleware.build(Rails.application))

    [collection, detail_path(year: 1910, id: resident.id)].each do |path|
      client.get("#{path}.json", headers: { 'Origin' => origin })

      expect(client.response).to have_http_status(:ok)
      expect(client.response.headers['Access-Control-Allow-Origin']).to eq(origin)
      expect(client.response.headers['Access-Control-Allow-Credentials']).to be_nil
    end
  end

  def detail_path(year:, id:)
    api_v1_census_record_path(jurisdiction: 'us', year:, id:)
  end

  def resident(**attributes)
    create(:census1910_record, **{ locality:, reviewed_at: Time.current }.merge(attributes))
  end

  def item_ids
    response.parsed_body.fetch('items').pluck('id')
  end
end
