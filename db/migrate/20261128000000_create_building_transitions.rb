# frozen_string_literal: true

class CreateBuildingTransitions < ActiveRecord::Migration[8.0]
  def up
    if Rails.env.production? && ENV['BUILDING_TRANSITION_CUTOVER'] != '1'
      raise ActiveRecord::MigrationError, 'Stop the legacy release before setting BUILDING_TRANSITION_CUTOVER=1 and migrating.'
    end
    # Prevent legacy writes between copying the links and removing the columns.
    execute 'LOCK TABLE buildings IN ACCESS EXCLUSIVE MODE'
    orphan = select_value('SELECT id FROM buildings WHERE hive_year IS NOT NULL AND parent_id IS NULL LIMIT 1')
    if orphan
      raise ActiveRecord::MigrationError, "Building ##{orphan} has a split year without a predecessor. Resolve it before migrating."
    end
    check_legacy_cycles

    create_table :building_transitions do |t|
      t.references :predecessor, null: false, foreign_key: { to_table: :buildings, on_delete: :cascade }, index: false
      t.references :successor, null: false, foreign_key: { to_table: :buildings, on_delete: :cascade }
      t.string :transition_type, null: false
      t.integer :effective_year
      t.timestamps

      t.index %i[predecessor_id successor_id], unique: true
      t.check_constraint 'predecessor_id <> successor_id', name: 'building_transitions_distinct_buildings'
      t.check_constraint "transition_type IN ('split', 'combination')", name: 'building_transitions_known_type'
    end

    execute <<~SQL
      INSERT INTO building_transitions (predecessor_id, successor_id, transition_type, effective_year, created_at, updated_at)
      SELECT parent_id, id, 'split', hive_year, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM buildings
      WHERE parent_id IS NOT NULL
    SQL
    remove_reference :buildings, :parent, foreign_key: { to_table: :buildings }
    remove_column :buildings, :hive_year
  end

  def down
    execute 'LOCK TABLE buildings, building_transitions IN ACCESS EXCLUSIVE MODE'
    unless select_value(<<~SQL).nil?
      SELECT successor_id FROM building_transitions
      GROUP BY successor_id
      HAVING COUNT(*) > 1 OR BOOL_OR(transition_type <> 'split')
      LIMIT 1
    SQL
      raise ActiveRecord::IrreversibleMigration, 'The legacy building columns cannot store combinations or multiple predecessors.'
    end

    add_reference :buildings, :parent, foreign_key: { to_table: :buildings }
    add_column :buildings, :hive_year, :integer
    execute <<~SQL
      UPDATE buildings
      SET parent_id = predecessor_id, hive_year = effective_year
      FROM building_transitions
      WHERE buildings.id = successor_id
    SQL
    drop_table :building_transitions
  end

  private

  def check_legacy_cycles
    building_id = select_value(<<~SQL)
      WITH RECURSIVE ancestors(building_id, ancestor_id) AS (
        SELECT id, parent_id FROM buildings WHERE parent_id IS NOT NULL
        UNION
        SELECT ancestors.building_id, buildings.parent_id
        FROM ancestors JOIN buildings ON buildings.id = ancestors.ancestor_id
        WHERE buildings.parent_id IS NOT NULL
      )
      SELECT building_id FROM ancestors WHERE building_id = ancestor_id LIMIT 1
    SQL
    return unless building_id

    raise ActiveRecord::MigrationError, "Legacy predecessor links contain a cycle through building ##{building_id}."
  end
end
