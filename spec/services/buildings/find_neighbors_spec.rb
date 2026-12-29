# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::FindNeighbors do
  let(:center) { create(:building, :reviewed, lat: 41, lon: -75) }
  let(:guest) { Ability.new(nil) }

  def marker(lat: 41, lon: -75)
    create(:building, :reviewed, locality: center.locality, lat:, lon:)
  end

  def neighbors(building = center, ability: guest)
    described_class.new(building:, ability:).for_detail_page
  end

  it 'loads only IDs and preloaded address fields for Forge' do
    other = marker
    row = described_class.new(building: center, ability: guest).for_forge.sole
    expect(row.id).to eq(other.id)
    expect(row).to be_readonly
    expect(row.attribute_names).to eq(['id'])
    expect(row.association(:addresses)).to be_loaded
    expect(row.addresses.sole.attribute_names).to match_array(%w[id building_id is_primary house_number prefix name suffix city])
  end

  it 'matches Geocoder distances at the last latitude increment inside the radius and excludes box corners' do
    inside = marker(lat: '41.0014473178')
    marker(lat: '41.0014473179')
    marker(lat: 41.0012, lon: -74.9988)
    west = marker(lon: -75.001)
    reference = center.nearbys(Building::NEARBY_DISTANCE).order(:id).to_a

    expect(reference.map(&:id)).to eq([west.id, inside.id])
    expect(neighbors.map { |row| [row.id, row.distance] }).to eq(reference.map { |row| [row.id, row.distance] })
  end

  it 'includes coincident buildings and breaks ties across the cutoff by ID, excluding the center' do
    same = marker
    tied = Array.new(6) { |i| marker(lat: i.even? ? 41.0001 : 40.9999) }
    rows = neighbors
    expect(rows.map(&:id)).to eq([same, *tied.first(4)].map(&:id))
    expect(rows.first.distance).to eq(0)
    expect(rows.drop(1).map(&:distance).uniq.size).to eq(1)
  end

  it 'applies each viewer’s permissions before limiting the result' do
    author = create(:active_user)
    draft = create(:building, locality: center.locality, lat: 41, lon: -75, created_by: author)
    published = Array.new(5) { |i| marker(lat: 41.0001 + i * 0.0001) }
    expect(neighbors.map(&:id)).to eq(published.map(&:id))
    expect(neighbors(ability: Ability.new(author)).map(&:id)).to eq([draft, *published.first(4)].map(&:id))
  end

  it 'reuses a prepared statement across centers and preloads addresses' do
    other = marker(lat: 41.0003, lon: -75.0005)
    queries = []
    capture = lambda do |event|
      queries << event.payload if event.payload[:sql].include?('ASIN(')
    end
    Building.with_connection do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        row = neighbors.sole
        expect(row.id).to eq(other.id)
        expect(row.association(:addresses)).to be_loaded
        expect(neighbors(other).sole.id).to eq(center.id)
      end
    end
    expect(queries.size).to eq(2)
    expect(queries.first[:statement_name]).to be_present
    expect(queries.last[:statement_name]).to eq(queries.first[:statement_name])
  end
end
