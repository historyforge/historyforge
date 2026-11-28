# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261128000000_create_building_transitions')

RSpec.describe CreateBuildingTransitions do
  it 'backfills dated and undated splits while keeping both building IDs' do
    predecessor, dated, undated = create_list(:building, 3)
    connection = Building.connection

    ActiveRecord::Migration.suppress_messages do
      described_class.new.migrate(:down)
      connection.execute("UPDATE buildings SET parent_id = #{predecessor.id}, hive_year = 1911 WHERE id = #{dated.id}")
      connection.execute("UPDATE buildings SET parent_id = #{predecessor.id} WHERE id = #{undated.id}")
      described_class.new.migrate(:up)
    end

    expect(BuildingTransition.order(:successor_id).pluck(:predecessor_id, :successor_id, :transition_type, :effective_year))
      .to eq([[predecessor.id, dated.id, 'split', 1911], [predecessor.id, undated.id, 'split', nil]])
    expect(connection.columns(:buildings).map(&:name)).not_to include('parent_id', 'hive_year')
  end

  it 'refuses a downgrade that would discard combinations' do
    first, second = create_list(:building, 2)
    BuildingTransition.create!(predecessor: first, successor: second, transition_type: 'combination')

    expect do
      ActiveRecord::Migration.suppress_messages { described_class.new.migrate(:down) }
    end.to raise_error(ActiveRecord::IrreversibleMigration)
  end
end
