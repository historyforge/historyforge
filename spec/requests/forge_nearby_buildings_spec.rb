# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Forge Nearby buildings', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:center) { create(:building, :reviewed, lat: 41, lon: -75) }

  def nearby(building)
    get forge_building_photos_path(building, format: :json)
    expect(response).to have_http_status(:ok)
    response.parsed_body.fetch('nearby')
  end

  it 'limits readable neighbors to eight in Forge and five on the detail page, breaking ties by ID' do
    draft = create(:building, locality: center.locality, lat: 41, lon: -75)
    tied = Array.new(9) { create(:building, :reviewed, locality: center.locality, lat: 41.0001, lon: -75) }

    expect(nearby(center).pluck('id')).to eq(tied.first(8).map(&:id))
    get building_path(center)
    expect(response.parsed_body.css('#building-list a').pluck('href')).to eq(tied.first(5).map { |row| building_path(row) })

    sign_in create(:builder)
    expect(nearby(center).pluck('id')).to eq([draft, *tied.first(7)].map(&:id))
  end

  it 'reuses the prepared query across centers and displays the primary address without a year' do
    old = build(:address, is_primary: false, year: 1890)
    primary = build(:address, house_number: '12', prefix: 'N', name: 'Oak', suffix: 'St', city: 'Ithaca', year: 1920)
    other = create(:building, :reviewed, locality: center.locality, lat: 41.0002, lon: -75, addresses: [old, primary])
    create(:building, :reviewed, locality: center.locality, lat: 41.0013, lon: -74.9985)
    queries = []
    capture = lambda do |event|
      queries << event.payload if event.payload[:sql].include?('ASIN(')
    end
    Building.with_connection do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        expect(nearby(center)).to eq([{ 'id' => other.id, 'address' => '12 N Oak St Ithaca' }])
        expect(nearby(other).pluck('id')).to eq([center.id])
      end
    end
    expect(queries.size).to eq(2)
    expect(queries.first[:statement_name]).to be_present
    expect(queries.last[:statement_name]).to eq(queries.first[:statement_name])
  end
end
