# frozen_string_literal: true

require_relative '20261128000000_create_building_transitions'

# Deploy only after all running applications use building_transitions.
class RetireLegacyBuildingSplits < ActiveRecord::Migration[8.0]
  def up
    execute "SET LOCAL lock_timeout = '3s'"
    execute 'LOCK TABLE buildings IN SHARE ROW EXCLUSIVE MODE'
    orphan = select_value('SELECT id FROM buildings WHERE parent_id IS NULL AND hive_year IS NOT NULL LIMIT 1')
    if orphan
      raise ActiveRecord::MigrationError, "Building ##{orphan} has a standalone hive_year. Resolve its recorded year before removing the column."
    end

    CreateBuildingTransitions.new.remove_legacy_bridge
    remove_reference :buildings, :parent, foreign_key: { to_table: :buildings }
    remove_column :buildings, :hive_year
  end

  def down
    execute "SET LOCAL lock_timeout = '3s'"
    add_reference :buildings, :parent, foreign_key: { to_table: :buildings }
    add_column :buildings, :hive_year, :integer
    execute <<~SQL
      UPDATE buildings SET parent_id = splits.predecessor_id, hive_year = splits.effective_year
      FROM (
        SELECT successor_id, MIN(predecessor_id) AS predecessor_id, MIN(effective_year) AS effective_year
        FROM building_transitions GROUP BY successor_id
        HAVING COUNT(*) = 1 AND MIN(transition_type) = 'split'
      ) splits
      WHERE buildings.id = splits.successor_id
    SQL
    CreateBuildingTransitions.new.install_legacy_bridge
  end
end
