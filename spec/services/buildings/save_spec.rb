# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::Save do
  let(:locality) { create(:locality) }
  let(:building) { create(:building, locality:) }
  let(:first) { create(:building, locality:) }
  let(:second) { create(:building, locality:) }

  def save_split(year, parent = nil)
    described_class.run(building, {}, split_origin: { parent_id: parent&.id, year: }, history_revision: building.history_revision)
  end

  def save_combination(year, *members, revision: building.history_revision, **attributes)
    described_class.run(building, attributes, combinations: [{ year:, building_ids: members.map(&:id) }], history_revision: revision)
  end

  it 'creates, corrects, and removes a split while keeping both buildings and their census attachments' do
    recorded = create(:census1910_record, locality:, building: first)
    expect(save_split(1911, first)).to be(true)
    split = building.reload.incoming_history.sole
    expect(first.reload.outgoing_history.sole).to eq(split)

    expect(save_split(1915, first)).to be(true)
    expect(building.reload.incoming_history.sole).to have_attributes(effective_year: 1915, predecessor: first, successor: building)

    expect(save_split(nil)).to be(true)
    expect(building.reload.incoming_history).to be_empty
    expect(first.reload.outgoing_history).to be_empty
    expect(recorded.reload.building).to eq(first)
  end

  it 'updates a combination together, preserving the retained link when the other is removed' do
    expect(save_combination(1920, first, second)).to be(true)
    links = building.reload.incoming_history.index_by(&:predecessor_id)
    expect(links.keys).to contain_exactly(first.id, second.id)
    expect(links.values.map(&:effective_year)).to eq([1920, 1920])

    expect(save_combination(nil, first)).to be(true)
    expect(building.reload.incoming_history.sole.predecessor).to eq(links.fetch(first.id).predecessor)
    expect(first.reload.outgoing_history.sole.effective_year).to be_nil
    expect(second.reload.outgoing_history).to be_empty
  end

  it 'leaves both histories intact when a selected unit has already combined elsewhere' do
    elsewhere = create(:building, locality:)
    second.update!(combined_into: elsewhere, combined_year: 1920)
    expect(save_combination(1930, first, second)).to be(false)

    expect(building.errors.full_messages).to include('An earlier dwelling is already linked to another combined building.')
    expect(first.reload.combined_into).to be_nil
    expect(second.reload).to have_attributes(combined_into: elsewhere, combined_year: 1920)
  end

  it 'can clear one relationship while leaving the other intact' do
    expect(save_split(1911, first)).to be(true)
    expect(save_combination(1930, second)).to be(true)

    expect(save_split(nil)).to be(true)
    expect(building.reload.parent_id).to be_nil
    expect(second.reload).to have_attributes(combined_into: building, combined_year: 1930)
  end

  it 'rolls back the split and ordinary attributes when the combination fails' do
    name = building.name
    elsewhere = create(:building, locality:)
    second.update!(combined_into: elsewhere, combined_year: 1920)

    expect(described_class.run(building, { name: 'Uncommitted name' },
                              split_origin: { parent_id: first.id, year: 1911 },
                              combinations: [{ building_ids: [second.id], year: 1930 }],
                              history_revision: building.history_revision)).to be(false)

    expect(building.reload).to have_attributes(name:, parent_id: nil, hive_year: nil)
    expect(second.reload).to have_attributes(combined_into: elsewhere, combined_year: 1920)
  end

  it 'can remove a combination and correct the resulting building’s locality in one edit' do
    expect(save_combination(1920, first)).to be(true)
    elsewhere = create(:locality)

    expect(save_combination(nil, locality: elsewhere)).to be(true)

    expect(building.reload.locality).to eq(elsewhere)
    expect(first.reload).to have_attributes(locality:, combined_into_id: nil, combined_year: nil)
  end

  it 'rejects a stale edit without saving its other building attributes or deleting a newer link' do
    old_revision = building.history_revision
    original_name = building.name
    expect(save_combination(1920, first, second)).to be(true)

    expect(save_combination(1910, first, revision: old_revision, name: 'Uncommitted name')).to be(false)
    expect(building.reload.name).to eq(original_name)
    expect(building.combined_from.pluck(:id, :combined_year))
      .to contain_exactly([first.id, 1920], [second.id, 1920])
  end

  context 'when a legacy locality year makes address history invalid' do
    let(:address) { building.address }

    before do
      locality.update_column(:year_street_renumber, 1499)
      address.update!(house_number: '17', name: 'Mill', prefix: 'E', suffix: 'St')
      building.addresses.create!(house_number: '117', name: 'Mill', prefix: 'E', suffix: 'St')
      create(:census1910_record, locality:, building:, street_house_number: '17',
                                 street_name: 'Mill', street_prefix: 'E', street_suffix: 'St')
    end

    it 'returns the address validation error and rolls back an ordinary edit' do
      original_name = building.name

      expect(described_class.run(building, { name: 'Uncommitted name' })).to be(false)

      expect(building.errors[:base]).to include('Year must be in 1500..2100')
      expect(Building.find(building.id).name).to eq(original_name)
      expect(address.reload.year).to be_nil
    end

    it 'rolls back ordinary attributes and both history links from a history edit' do
      original_name = building.name
      saved = described_class.run(building, { name: 'Uncommitted name' },
                                  split_origin: { parent_id: first.id, year: 1911 },
                                  combinations: [{ building_ids: [second.id], year: 1930 }],
                                  history_revision: building.history_revision)

      expect(saved).to be(false)
      expect(building.errors[:base]).to include('Year must be in 1500..2100')
      expect(Building.find(building.id)).to have_attributes(name: original_name, parent_id: nil, hive_year: nil)
      expect(second.reload).to have_attributes(combined_into_id: nil, combined_year: nil)
      expect(address.reload.year).to be_nil
    end
  end
end
