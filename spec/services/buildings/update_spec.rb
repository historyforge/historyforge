# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::Update do
  let(:locality) { create(:locality) }
  let(:building) { create(:building, locality:) }
  let(:first) { create(:building, locality:) }
  let(:second) { create(:building, locality:) }

  def save_history(type, year, *predecessors, revision: building.predecessor_revision, **attributes)
    described_class.run(building, attributes.merge(
      predecessor_revision: revision,
      predecessor_groups_attributes: [{ transition_type: type, effective_year: year, predecessor_ids: predecessors.map(&:id) }],
    ))
  end

  it 'creates, corrects, and removes a split while keeping both buildings and their census attachments' do
    recorded = create(:census1910_record, locality:, building: first)
    expect(save_history('split', 1911, first)).to be(true)
    split = building.reload.incoming_transitions.sole
    expect(first.reload.outgoing_transitions.sole).to eq(split)

    expect(save_history('split', 1915, first)).to be(true)
    expect(split.reload).to have_attributes(effective_year: 1915, predecessor: first, successor: building)

    expect(save_history('split', nil)).to be(true)
    expect(building.reload.incoming_transitions).to be_empty
    expect(first.reload.outgoing_transitions).to be_empty
    expect(recorded.reload.building).to eq(first)
  end

  it 'updates a combination together, preserving the retained link when the other is removed' do
    expect(save_history('combination', 1920, first, second)).to be(true)
    links = building.reload.incoming_transitions.index_by(&:predecessor_id)
    expect(links.keys).to contain_exactly(first.id, second.id)
    expect(links.values.map(&:effective_year)).to eq([1920, 1920])

    expect(save_history('combination', nil, first)).to be(true)
    expect(building.reload.incoming_transitions.sole).to eq(links.fetch(first.id))
    expect(first.reload.outgoing_transitions.sole.effective_year).to be_nil
    expect(second.reload.outgoing_transitions).to be_empty
  end

  it 'rejects a stale edit without saving its other building attributes or deleting a newer link' do
    old_revision = building.predecessor_revision
    original_name = building.name
    expect(save_history('combination', 1920, first, second)).to be(true)

    expect(save_history('combination', 1910, first, revision: old_revision, name: 'Uncommitted name')).to be(false)
    expect(building.reload.name).to eq(original_name)
    expect(building.incoming_transitions.pluck(:predecessor_id, :effective_year))
      .to contain_exactly([first.id, 1920], [second.id, 1920])
  end
end
