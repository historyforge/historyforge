# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BuildingTransition do
  let(:locality) { create(:locality) }
  let(:first) { create(:building, locality:) }
  let(:second) { create(:building, locality:) }
  let(:third) { create(:building, locality:) }

  it 'uses the same link on both ends and allows more than one successor' do
    link = described_class.create!(predecessor: first, successor: second, transition_type: 'split')
    other = described_class.create!(predecessor: first, successor: third, transition_type: 'split', effective_year: 1920)

    expect(second.incoming_transitions.sole).to eq(link)
    expect(first.outgoing_transitions).to contain_exactly(link, other)
    expect(link.effective_year).to be_nil
  end

  it 'keeps both endpoints in the same locality when a building moves' do
    described_class.create!(predecessor: first, successor: second, transition_type: 'split')
    elsewhere = create(:locality)
    expect(first.update(locality: elsewhere)).to be(false)
    expect(second.update(locality: elsewhere)).to be(false)
    expect(first.reload.locality).to eq(second.reload.locality)
  end

  it 'rejects self-links, repeated endpoints, and a cycle of three buildings' do
    described_class.create!(predecessor: first, successor: second, transition_type: 'split')
    described_class.create!(predecessor: second, successor: third, transition_type: 'combination')

    self_link = described_class.new(predecessor: first, successor: first, transition_type: 'split')
    duplicate = described_class.new(predecessor: first, successor: second, transition_type: 'combination')
    cycle = described_class.new(predecessor: third, successor: first, transition_type: 'combination')

    expect(self_link).not_to be_valid
    expect(self_link.errors[:predecessor]).to include('must be a different building')
    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:predecessor_id]).to include('has already been taken')
    expect(cycle).not_to be_valid
    expect(cycle.errors[:predecessor]).to include('would create a cycle')
  end

  it 'rejects duplicate links across editor groups before attempting to save them' do
    first.predecessor_groups_attributes = [
      { predecessor_ids: [second.id], transition_type: 'split', effective_year: 1910 },
      { predecessor_ids: [second.id], transition_type: 'combination', effective_year: 1920 },
    ]

    expect(first.save).to be(false)
    expect(first.errors[:base]).to include('Select each predecessor only once.')
    expect(first.reload.incoming_transitions).to be_empty
  end
end
