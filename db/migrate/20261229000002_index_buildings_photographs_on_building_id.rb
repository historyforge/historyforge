# frozen_string_literal: true

# Find photographs for one building without scanning every photograph link.
class IndexBuildingsPhotographsOnBuildingId < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    add_index :buildings_photographs, :building_id, algorithm: :concurrently
  end

  def down
    remove_index :buildings_photographs, :building_id, algorithm: :concurrently
  end
end
