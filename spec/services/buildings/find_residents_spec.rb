# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::FindResidents do
  let(:locality) { create(:locality) }
  let(:building) { create(:building, :reviewed, locality:) }
  let(:first) { create(:building, :reviewed, locality:) }
  let(:second) { create(:building, :reviewed, locality:) }

  def row(year, origin, reviewed_at: Time.current)
    create(:"census#{year}_record", building: origin, locality:, reviewed_at:, family_id: 1)
  end

  def link(earlier, type, year)
    if type == 'split'
      building.update!(parent: earlier, hive_year: year)
    else
      earlier.update!(combined_into: building, combined_year: year)
    end
  end

  it 'uses the successor in the cutoff year and the predecessor before it' do
    link(first, 'split', 1910)
    earlier = row(1900, first)
    row(1900, building)
    row(1910, first)
    at_cutoff = row(1910, building)

    expect(described_class.call(building:)).to eq([earlier, at_cutoff])
  end

  it 'returns readable census rows from both earlier dwellings without treating repeated family numbers as duplicates' do
    link(first, 'combination', 1920)
    link(second, 'combination', 1920)
    one = row(1910, first)
    two = row(1910, second)
    row(1910, first, reviewed_at: nil)
    row(1920, first)
    later = row(1920, building)

    expect(described_class.call(building:, year: 1910)).to contain_exactly(one, two)
    expect(described_class.call(building:, year: 1920)).to eq([later])

    second.update!(reviewed_at: nil)
    expect(described_class.call(building:, year: 1910)).to eq([one])
  end

  it 'keeps census evidence on the original dwelling when a unit splits off and rejoins it' do
    first.update!(parent: building, hive_year: 1910, combined_into: building, combined_year: 1930)
    original = row(1900, building)
    row(1900, first)
    retained = row(1910, building)
    unit = row(1910, first)
    reunited = row(1930, building)
    row(1930, first)

    expect(described_class.call(building:, year: 1900)).to eq([original])
    expect(described_class.call(building:, year: 1910)).to contain_exactly(retained, unit)
    expect(described_class.call(building:, year: 1930)).to eq([reunited])
  end

  it 'includes census rows from a combining dwelling after its split parent is deleted' do
    first.update!(parent: second, hive_year: 1920, combined_into: building, combined_year: 1930)
    resident = row(1910, first)

    second.destroy!

    expect(first.reload).to have_attributes(parent_id: nil, hive_year: 1920)
    expect(described_class.call(building:, year: 1910)).to eq([resident])
  end

  it 'keeps a combination with an unknown year available for navigation without importing its census rows' do
    link(first, 'combination', nil)
    row(1910, first)
    current = row(1910, building)

    expect(described_class.call(building:, year: 1910)).to eq([current])
  end
end
