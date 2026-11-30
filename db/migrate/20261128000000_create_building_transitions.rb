# frozen_string_literal: true

class CreateBuildingTransitions < ActiveRecord::Migration[8.0]
  def up
    # Readers continue using the old columns while the indexed split links are copied.
    # Serialize writers with the copy and trigger installation so no legacy edit is missed.
    execute "SET LOCAL lock_timeout = '3s'"
    execute 'LOCK TABLE buildings IN SHARE ROW EXCLUSIVE MODE'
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
    install_legacy_bridge
  end

  def down
    execute "SET LOCAL lock_timeout = '3s'"
    execute 'LOCK TABLE buildings, building_transitions IN SHARE ROW EXCLUSIVE MODE'
    unless select_value(<<~SQL).nil?
      SELECT successor_id FROM building_transitions
      GROUP BY successor_id
      HAVING COUNT(*) > 1 OR BOOL_OR(transition_type <> 'split')
      LIMIT 1
    SQL
      raise ActiveRecord::IrreversibleMigration, 'The legacy building columns cannot store combinations or multiple predecessors.'
    end

    remove_legacy_bridge
    drop_table :building_transitions
  end

  def install_legacy_bridge
    install_legacy_writer
    install_legacy_projection
  end

  def remove_legacy_bridge
    execute 'DROP TRIGGER write_legacy_building_split ON buildings'
    execute 'DROP TRIGGER project_legacy_building_split ON building_transitions'
    execute 'DROP FUNCTION write_legacy_building_split()'
    execute 'DROP FUNCTION project_legacy_building_split()'
  end

  private

  # Old app instances can still submit the two legacy fields. Translate those writes
  # into changes to the canonical links. A legacy form cannot replace a combination.
  def install_legacy_writer
    execute <<~SQL
      CREATE FUNCTION write_legacy_building_split() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        link building_transitions%ROWTYPE;
      BEGIN
        SELECT * INTO link FROM building_transitions WHERE successor_id = NEW.id ORDER BY id LIMIT 1;
        IF link.id IS NULL AND NEW.parent_id IS NULL THEN
          RETURN NULL;
        END IF;
        IF link.transition_type = 'combination' OR EXISTS (
          SELECT 1 FROM building_transitions WHERE successor_id = NEW.id AND id <> link.id
        ) THEN
          IF NEW.parent_id IS NOT NULL THEN
            RAISE EXCEPTION 'This building history requires the transition editor' USING ERRCODE = '23514';
          END IF;
          RETURN NULL;
        END IF;
        IF link.predecessor_id IS NOT DISTINCT FROM NEW.parent_id AND
           link.effective_year IS NOT DISTINCT FROM NEW.hive_year THEN
          RETURN NULL;
        END IF;

        IF NEW.parent_id IS NULL THEN
          DELETE FROM building_transitions WHERE id = link.id;
          RETURN NULL;
        END IF;

        IF NEW.parent_id IS DISTINCT FROM link.predecessor_id THEN
          PERFORM pg_advisory_xact_lock(301, 0);
          IF EXISTS (SELECT 1 FROM buildings WHERE id = NEW.parent_id AND locality_id IS DISTINCT FROM NEW.locality_id)
             OR EXISTS (
               WITH RECURSIVE successors(id) AS (
                 SELECT NEW.id::bigint
                 UNION
                 SELECT t.successor_id FROM successors JOIN building_transitions t ON t.predecessor_id = successors.id
               )
               SELECT 1 FROM successors WHERE id = NEW.parent_id
             ) THEN
            RAISE EXCEPTION 'Invalid split predecessor for building %', NEW.id USING ERRCODE = '23514';
          END IF;
        END IF;

        IF link.id IS NULL THEN
          INSERT INTO building_transitions (predecessor_id, successor_id, transition_type, effective_year, created_at, updated_at)
          VALUES (NEW.parent_id, NEW.id, 'split', NEW.hive_year, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);
        ELSE
          UPDATE building_transitions SET predecessor_id = NEW.parent_id, effective_year = NEW.hive_year,
                 updated_at = CURRENT_TIMESTAMP WHERE id = link.id;
        END IF;
        RETURN NULL;
      END;
      $$;
      CREATE TRIGGER write_legacy_building_split AFTER INSERT OR UPDATE OF parent_id, hive_year ON buildings
      FOR EACH ROW EXECUTE FUNCTION write_legacy_building_split();
    SQL
  end

  # The previous release can display exactly one incoming split. It sees a blank
  # predecessor for richer histories. Updating only changed values ends recursion.
  def install_legacy_projection
    execute <<~SQL
      CREATE FUNCTION project_legacy_building_split() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        affected_id bigint;
        parent bigint;
        cutoff integer;
      BEGIN
        FOR affected_id IN SELECT DISTINCT id FROM unnest(ARRAY[OLD.successor_id, NEW.successor_id]) ids(id)
                           WHERE id IS NOT NULL LOOP
          PERFORM 1 FROM buildings WHERE id = affected_id FOR NO KEY UPDATE;
          SELECT MIN(predecessor_id), MIN(effective_year) INTO parent, cutoff
            FROM building_transitions WHERE successor_id = affected_id
            HAVING COUNT(*) = 1 AND MIN(transition_type) = 'split';
          UPDATE buildings SET parent_id = parent, hive_year = cutoff
            WHERE id = affected_id AND (parent_id IS DISTINCT FROM parent OR
                                        (parent IS NOT NULL AND hive_year IS DISTINCT FROM cutoff));
        END LOOP;
        RETURN NULL;
      END;
      $$;
      CREATE TRIGGER project_legacy_building_split AFTER INSERT OR UPDATE OR DELETE ON building_transitions
      FOR EACH ROW EXECUTE FUNCTION project_legacy_building_split();
    SQL
  end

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
