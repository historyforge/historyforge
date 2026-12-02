# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BuildingHistory do
  let(:locality) { create(:locality) }
  let(:original) { create(:building, locality:) }
  let(:first) { create(:building, locality:) }
  let(:second) { create(:building, locality:) }

  it 'preserves progressive splits and reads the relationship from both directions' do
    first.update!(parent: original, hive_year: 1910)
    second.update!(parent: original, hive_year: 1930)

    expect(original.reload.outgoing_history)
      .to contain_exactly(first.incoming_history.sole, second.incoming_history.sole)
    expect(original.outgoing_history.map(&:effective_year)).to contain_exactly(1910, 1930)
  end

  it 'permits earlier units to rejoin the original building without creating a split ancestry cycle' do
    first.update!(parent: original, hive_year: 1910, combined_into: original, combined_year: 1950)
    second.update!(parent: original, hive_year: 1930, combined_into: original, combined_year: 1950)

    expect(original.reload.incoming_history.map(&:predecessor)).to contain_exactly(first, second)
    expect(original.incoming_history.map(&:effective_year)).to eq([1950, 1950])
    expect(original.outgoing_history.map(&:effective_year)).to contain_exactly(1910, 1930)
  end

  it 'rejects self-links, circular split ancestry, and circular combination chains' do
    first.update!(parent: original, combined_into: second)
    second.update!(parent: first)

    expect(original.update(parent: second)).to be(false)
    expect(original.errors[:parent]).to include('would create a cycle')
    expect(second.update(combined_into: first)).to be(false)
    expect(second.errors[:combined_into]).to include('would create a cycle')
    expect(first.update(combined_into: first)).to be(false)
    expect(first.errors[:combined_into]).to include('must be a different building')
  end

  it 'rejects a move to a different locality from either end of a link' do
    first.update!(parent: original)
    second.update!(combined_into: original)
    elsewhere = create(:locality)

    [first, original, second].each { |record| expect(record.update(locality: elsewhere)).to be(false) }
  end

  it 'locks building history before deletion clears split links' do
    first.update!(parent: original, hive_year: 1910)
    statements = []
    capture_sql = ->(_name, _start, _finish, _id, payload) { statements << payload.fetch(:sql) }

    ActiveSupport::Notifications.subscribed(capture_sql, 'sql.active_record') { original.destroy! }

    history_statements = statements.grep(/pg_advisory_xact_lock|UPDATE "buildings" SET "parent_id"/)
    expect(history_statements).to match([/pg_advisory_xact_lock/, /UPDATE "buildings" SET "parent_id"/])
  end

  it 'allows a single split origin in the submitted editor groups' do
    original.predecessor_groups_attributes = [
      { predecessor_ids: [first.id], transition_type: 'split', effective_year: 1910 },
      { predecessor_ids: [second.id], transition_type: 'split', effective_year: 1920 },
    ]

    expect(original.save).to be(false)
    expect(original.errors[:base]).to include('Select only one building to split from.')
    expect(original.reload.incoming_history).to be_empty
  end
end
