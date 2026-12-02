# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261130000000_retire_legacy_building_splits')

RSpec.describe RetireLegacyBuildingSplits do
  let(:migration) { described_class.new }
  let(:connection) { Building.connection }
  let(:locality) { create(:locality) }

  it 'retains all transition IDs and restores only representable splits when rolled back' do
    first, second, combined, child = create_list(:building, 4, locality:)
    rows = [[first, combined, 'combination', 1920], [second, combined, 'combination', nil], [first, child, 'split', 1911]]
    ids = rows.map do |earlier, later, type, year|
      BuildingTransition.create!(predecessor: earlier, successor: later, transition_type: type, effective_year: year).id
    end

    ActiveRecord::Migration.suppress_messages do
      migration.migrate(:down)
      expect(connection.select_rows("SELECT parent_id, hive_year FROM buildings WHERE id = #{child.id}")).to eq([[first.id, 1911]])
      expect(connection.select_value("SELECT parent_id FROM buildings WHERE id = #{combined.id}")).to be_nil
      connection.execute("UPDATE buildings SET hive_year = 1912 WHERE id = #{child.id}")
      migration.migrate(:up)
    end

    expect(connection.columns(:buildings).map(&:name)).not_to include('parent_id', 'hive_year')
    expect(BuildingTransition.order(:id).ids).to eq(ids)
    expect(BuildingTransition.find(ids.last).effective_year).to eq(1912)
  end

  it 'preserves the evidence when both migrations run from the original schema' do
    parent, dated, undated = create_list(:building, 3, locality:)
    census = create(:census1910_record, building: parent, locality:)
    bridge = CreateBuildingTransitions.new

    ActiveRecord::Migration.suppress_messages do
      migration.migrate(:down)
      bridge.migrate(:down)
      connection.execute("UPDATE buildings SET parent_id = #{parent.id}, hive_year = 1911 WHERE id = #{dated.id}")
      connection.execute("UPDATE buildings SET parent_id = #{parent.id} WHERE id = #{undated.id}")
      bridge.migrate(:up)
      migration.migrate(:up)
    end

    expect(connection.columns(:buildings).map(&:name)).not_to include('parent_id', 'hive_year')
    expect(BuildingTransition.order(:successor_id).pluck(:predecessor_id, :successor_id, :transition_type, :effective_year))
      .to eq([[parent.id, dated.id, 'split', 1911], [parent.id, undated.id, 'split', nil]])
    expect(census.reload.building_id).to eq(parent.id)
  end

  it 'leaves the bridge intact when a standalone legacy year needs attention' do
    child = create(:building, locality:)
    ActiveRecord::Migration.suppress_messages do
      migration.migrate(:down)
      connection.execute("UPDATE buildings SET hive_year = 1911 WHERE id = #{child.id}")
      expect { migration.migrate(:up) }.to raise_error(ActiveRecord::MigrationError, /standalone hive_year/)
    end
    expect(connection.select_value("SELECT hive_year FROM buildings WHERE id = #{child.id}")).to eq(1911)
  end
end
