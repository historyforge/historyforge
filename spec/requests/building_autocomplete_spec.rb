# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building autocomplete', type: :request do
  include Devise::Test::IntegrationHelpers

  def matching_ids
    get autocomplete_buildings_path, params: { term: 'Chamberlain' }, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:ok)
    response.parsed_body.pluck('id')
  end

  def on_chamberlain(number, **attributes)
    create(:building, **attributes, addresses: [build(:address, house_number: number.to_s, name: 'Chamberlain', prefix: nil, suffix: 'St')])
  end

  it 'filters unreadable buildings and duplicate addresses before taking five in street order' do
    6.times { |index| on_chamberlain(index + 1) }
    first = create(:building, :reviewed, addresses: [
      build(:address, house_number: '10', name: 'Chamberlain', prefix: nil, suffix: 'St'),
      build(:address, house_number: '11', name: 'Chamberlain', prefix: nil, suffix: 'St', is_primary: false)
    ])
    others = (12..16).map { |number| on_chamberlain(number, reviewed_at: Time.current) }

    expect(matching_ids).to eq([first.id, *others.first(4).map(&:id)])
    expect(response.parsed_body.first).to include('name' => first.name, 'address' => first.full_street_address)
    expect(response.parsed_body.first.keys).to contain_exactly('id', 'name', 'address', 'lat', 'lon')
  end

  it 'shows unreviewed suggestions only to readers authorized for those records' do
    owner = create(:active_user)
    public_building = on_chamberlain(10, reviewed_at: Time.current)
    owned = on_chamberlain(12, created_by: owner)
    private_building = on_chamberlain(14)

    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    [create(:active_user), owner, reviewer, create(:builder)].each do |reader|
      sign_in reader
      expected = [public_building, owned, private_building].select { |building| Ability.new(reader).can?(:read, building) }
      expect(matching_ids).to eq(expected.map(&:id))
      sign_out reader
    end
  end
end
