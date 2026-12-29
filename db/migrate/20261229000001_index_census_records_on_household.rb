# frozen_string_literal: true

# Index the household predicates shared by lookup and cache invalidation.
# Building and dwelling numbers only constrain some lookups.
class IndexCensusRecordsOnHousehold < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  YEARS = [1850, 1860, 1870, 1880, 1900, 1910, 1920, 1930, 1940, 1950].freeze

  def up
    YEARS.each do |year|
      columns = %i[locality_id family_id]
      columns << :enum_dist if year >= 1880
      add_index "census_#{year}_records", columns, name: "index_census_#{year}_records_on_household", algorithm: :concurrently
    end
  end

  def down
    YEARS.reverse_each do |year|
      remove_index "census_#{year}_records", name: "index_census_#{year}_records_on_household", algorithm: :concurrently
    end
  end
end
