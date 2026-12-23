# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building response formats', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:building) { create(:building, :reviewed) }

  it 'returns 406 for a search URL with a Markdown extension' do
    get buildings_path(format: :md)

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'returns 406 for a JSON-only Accept header on the full building URL' do
    get building_path(building), headers: { 'Accept' => 'application/json' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'returns 406 for an explicit JSON extension even when HTML is accepted' do
    get building_path(building, format: :json), headers: { 'Accept' => 'text/html' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'returns 406 for the old collection JSON URL' do
    get buildings_path(format: :json)

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'serves grid rows on the Building grid URL without pagination parameters' do
    building
    get grid_buildings_path(format: :json)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    expect(response.parsed_body.pluck('street_address').pluck('id')).to eq([building.id])
  end

  it 'preserves the Forge JSON field formatting when reading and updating a building' do
    address = build(:address, house_number: '16', prefix: 'N', name: 'Oak', suffix: 'St', city: 'Ithaca')
    building.update!(
      addresses: [address], year_earliest: 1848, year_earliest_circa: true, year_latest: nil,
      stories: 2, building_type_ids: [1, 3], frame_type_id: 1, lining_type_id: 2,
      architects_list: 'William Henry Miller, Jane Smith',
    )

    get forge_building_path(building, format: :json)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    payload = response.parsed_body
    expect(payload).to include(
      'id' => building.id, 'year_earliest' => '1848 (ca.)', 'year_latest' => '',
      'street_address' => '16 N Oak St Ithaca', 'building_type_ids' => [1, 3], 'type' => 'Public/Residence',
      'frame' => 'Wood', 'lining' => 'Brick', 'architects' => 'William Henry Miller, Jane Smith',
    )
    expect(payload.fetch('stories')).to be(2)

    sign_in create(:builder)
    patch building_path(building, format: :json), params: { building: { stories: 2.5, year_latest_circa: true } }, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(payload.merge('stories' => 2.5, 'year_latest' => 'Unknown'))
  end

  it 'serves the Forge photograph gallery as JSON' do
    get forge_building_photos_path(building, format: :json)

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload).to include('id' => building.id, 'photos' => [], 'nearby' => [])
    expect(payload).not_to have_key('census_records')
  end

  it 'serves the primary address on the Forge address URL' do
    get forge_building_address_path(building, format: :json)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq('id' => building.id, 'address' => building.primary_street_address)
  end

  it 'enforces building read access on the Forge detail, gallery, and address URLs' do
    building.update!(reviewed_at: nil)
    paths = [
      forge_building_path(building, format: :json),
      forge_building_photos_path(building, format: :json),
      forge_building_address_path(building, format: :json)
    ]

    paths.each do |path|
      get path
      expect(response).to redirect_to(root_path)
    end

    sign_in create(:builder)
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('id')).to eq(building.id)
    end
  end

  it 'returns 406 for unsupported Accept headers' do
    get building_path(building), headers: { 'Accept' => 'application/xml' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'keeps separate households under the census year in the existing Forge JSON' do
    first, second = create_list(:building, 2, :reviewed, locality: building.locality)
    [first, second].each do |predecessor|
      predecessor.update!(combined_into: building, combined_year: 1920)
    end
    earlier = [first, second].map do |predecessor|
      create(:census1910_record, building: predecessor, locality: building.locality, family_id: 1, reviewed_at: Time.current)
    end
    later = create(:census1920_record, building:, locality: building.locality, reviewed_at: Time.current)

    get forge_building_path(building, format: :json, people: '1910')

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload).not_to have_key('predecessors')
    households = payload.fetch('census_records')
    expect(households.keys).to eq(['1910'])
    expect(households.fetch('1910').map { |household| household.pluck('id') }).to eq(earlier.map { |row| [row.id] })
    expect(households.fetch('1910').flatten.pluck('id').count).to eq(2)

    get forge_building_path(building, format: :json, people: '1920')
    expect(response.parsed_body.fetch('census_records').fetch('1920').flatten.pluck('id')).to eq([later.id])
  end
end
