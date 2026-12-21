# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building response formats', type: :request do
  let(:building) { create(:building, :reviewed) }

  it 'returns 406 for a search URL with a Markdown extension' do
    get buildings_path(format: :md)

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'serves JSON when requested' do
    get building_path(building), headers: { 'Accept' => 'application/json' }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
    expect(response.parsed_body).to have_key('census_records')
    expect(response.parsed_body).not_to have_key('nearby')
  end

  it 'serves Forge JSON as an alternate building representation and supports the old gallery URL' do
    get building_path(building, format: :json, view: 'forge')

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload).to include('id' => building.id, 'photos' => [], 'nearby' => [])
    expect(payload).not_to have_key('census_records')

    get "/forge/buildings/#{building.id}/photographs"

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(payload)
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

    get building_path(building, format: :json, people: '1910')

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload).not_to have_key('predecessors')
    households = payload.fetch('census_records')
    expect(households.keys).to eq(['1910'])
    expect(households.fetch('1910').map { |household| household.pluck('id') }).to eq(earlier.map { |row| [row.id] })
    expect(households.fetch('1910').flatten.pluck('id').count).to eq(2)

    get building_path(building, format: :json, people: '1920')
    expect(response.parsed_body.fetch('census_records').fetch('1920').flatten.pluck('id')).to eq([later.id])
  end
end
