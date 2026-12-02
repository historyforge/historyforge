# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261130000000_retire_legacy_building_splits')

RSpec.describe CreateBuildingTransitions do
  before do
    ActiveRecord::Migration.suppress_messages { RetireLegacyBuildingSplits.new.migrate(:down) }
    legacy.reset_column_information
  end

  let(:legacy) { Class.new(ActiveRecord::Base) { self.table_name = 'buildings' } }
  let(:locality) { create(:locality) }
  let(:first) { create(:building, locality:) }
  let(:second) { create(:building, locality:) }
  let(:child) { create(:building, locality:) }

  def legacy_child
    legacy.find(child.id)
  end

  it 'backfills dated and undated splits and preserves a year entered without a parent' do
    dated, undated, year_only = create_list(:building, 3, locality:)
    ActiveRecord::Migration.suppress_messages do
      described_class.new.migrate(:down)
      legacy.find(dated.id).update!(parent_id: first.id, hive_year: 1911)
      legacy.find(undated.id).update!(parent_id: first.id)
      legacy.find(year_only.id).update!(hive_year: 1910)
      described_class.new.migrate(:up)
    end

    expect(BuildingTransition.order(:successor_id).pluck(:predecessor_id, :successor_id, :transition_type, :effective_year))
      .to eq([[first.id, dated.id, 'split', 1911], [first.id, undated.id, 'split', nil]])
    expect(legacy.find(year_only.id).hive_year).to eq(1910)
  end

  it 'synchronizes creation, reassignment, unknown years and removal across releases' do
    legacy_child.update!(parent_id: first.id, hive_year: 1911)
    link = child.reload.incoming_transitions.sole
    expect(link).to have_attributes(predecessor: first, effective_year: 1911)
    link.update!(effective_year: nil)
    expect(legacy_child).to have_attributes(parent_id: first.id, hive_year: nil)
    legacy_child.update!(parent_id: second.id)
    expect(link.reload.predecessor).to eq(second)
    legacy_child.update!(parent_id: nil)
    expect(child.incoming_transitions.reload).to be_empty

    child.incoming_transitions.create!(predecessor: first, transition_type: 'split', effective_year: 1920)
    expect(legacy_child).to have_attributes(parent_id: first.id, hive_year: 1920)
    first.destroy!
    expect(legacy_child.parent_id).to be_nil
    expect(child.incoming_transitions.reload).to be_empty
  end

  it 'mirrors an insert by the previous release and clears the projection when the new editor removes the split' do
    record = legacy.create!(name: 'Created during rollout', locality_id: locality.id, parent_id: first.id, hive_year: 1911)
    link = BuildingTransition.find_by!(successor_id: record.id)
    expect(link).to have_attributes(predecessor: first, transition_type: 'split', effective_year: 1911)

    link.destroy!
    expect(record.reload).to have_attributes(parent_id: nil, hive_year: nil)
  end

  it 'protects a richer history from a legacy edit and restores the projection when representable' do
    child.incoming_transitions.create!(predecessor: first, transition_type: 'split', effective_year: 1911)
    extra = child.incoming_transitions.create!(predecessor: second, transition_type: 'combination')
    legacy_child.update!(name: 'Ordinary legacy edit')
    expect(legacy_child.parent_id).to be_nil
    expect { legacy.transaction(requires_new: true) { legacy_child.update!(parent_id: first.id) } }
      .to raise_error(ActiveRecord::StatementInvalid, /requires the transition editor/)
    expect(child.incoming_transitions.count).to eq(2)
    extra.destroy!
    expect(legacy_child).to have_attributes(parent_id: first.id, hive_year: 1911)
  end

  it 'rejects cycles created by mixing the old and new editors' do
    child.incoming_transitions.create!(predecessor: first, transition_type: 'split')
    expect { legacy.transaction(requires_new: true) { legacy.find(first.id).update!(parent_id: child.id) } }
      .to raise_error(ActiveRecord::StatementInvalid, /Invalid split predecessor/)
  end

  it 'refuses a schema downgrade that would discard combinations' do
    child.incoming_transitions.create!(predecessor: first, transition_type: 'combination')
    expect { ActiveRecord::Migration.suppress_messages { described_class.new.migrate(:down) } }
      .to raise_error(ActiveRecord::IrreversibleMigration)
  end
end
