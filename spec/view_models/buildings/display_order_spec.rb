# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building display order' do
  let(:building) { create(:building, :reviewed, lat: nil, lon: nil) }

  def add_address(number, year)
    building.addresses.create!(house_number: number, name: 'Main', is_primary: false, year:)
  end

  it 'orders historical labels by descending year then ID, with undated addresses last' do
    undated = add_address('40', nil)
    earlier = add_address('30', 1880)
    first = add_address('10', 1900)
    second = add_address('20', 1900)
    building.addresses.load_target.reverse!

    expect(building.street_address_for_building_id(1910)).to eq(first.address)
    expect(Buildings::SearchFields.new(building).value('historical_addresses'))
      .to eq([first, second, earlier, undated].map(&:address).join(', '))
    picker = Buildings::PredecessorOptions.new(Building.new, Ability.new(nil))
    expect(picker.selected([building.id]).first.label).to end_with('(also recorded as 10 Main, 20 Main, 30 Main, 40 Main)')
  end

  it 'copies the last added address into the editor regardless of preload order' do
    building.addresses.create!(name: 'Elm', is_primary: false)
    building.addresses.create!(name: 'Oak', is_primary: false)
    building.addresses.load_target.reverse!

    expect(building.next_address.name).to eq('Oak')
    building.addresses.build(name: 'Cherry')
    expect(building.next_address.name).to eq('Cherry')
  end

  it 'sorts full names in the architect input' do
    building.architects_list = 'William Henry Miller, Jane Smith'
    expect(building.architects_list).to eq('Jane Smith, William Henry Miller')
  end

  it 'orders saved combinations by year then building ID with undated groups last' do
    members = [nil, 1920, 1900, 1900].map do |year|
      create(:building, :reviewed, locality: building.locality, combined_into: building, combined_year: year)
    end
    building.combined_from.load_target.reverse!
    form = Buildings::HistoryForm.new(building:, ability: Ability.new(nil))

    expect(form.combinations.map(&:year)).to eq([1900, 1920, nil])
    expect(form.combinations.first.selected.map(&:id)).to eq(members.last(2).map(&:id))
  end
end
