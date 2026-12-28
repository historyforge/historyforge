# frozen_string_literal: true

# Narrow nearby-building searches to the bounding box before calculating distance.
class IndexBuildingsOnLatLon < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    add_index :buildings, %i[lat lon], name: :index_buildings_on_lat_lon, algorithm: :concurrently
  end

  def down
    remove_index :buildings, name: :index_buildings_on_lat_lon, algorithm: :concurrently
  end
end
