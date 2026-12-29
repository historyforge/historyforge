# frozen_string_literal: true

class IndexCensusRecordsOnPageOrder < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  YEARS = [1850, 1860, 1870, 1880, 1900, 1910, 1920, 1930, 1940, 1950].freeze
  PAGE = <<~SQL.squish
    (page_number IS NULL), COALESCE(page_number, 0),
    (page_side IS NULL), COALESCE(page_side, ''),
    (line_number IS NULL), COALESCE(line_number, 0), id
  SQL
  DISTRICT_NUMBER = "NULLIF(regexp_replace(NULLIF(enum_dist, ''), '[^0-9]+', '', 'g'), '')::numeric"
  DISTRICT = <<~SQL.squish
    (ward IS NULL), COALESCE(ward, 0),
    (#{DISTRICT_NUMBER} IS NULL), COALESCE(#{DISTRICT_NUMBER}, 0), enum_dist
  SQL

  def up
    YEARS.each do |year|
      keys = year < 1880 ? PAGE : "#{DISTRICT}, #{PAGE}"
      add_index "census_#{year}_records", keys, name: "index_census_#{year}_records_on_page_order", algorithm: :concurrently
    end
  end

  def down
    YEARS.reverse_each do |year|
      remove_index "census_#{year}_records", name: "index_census_#{year}_records_on_page_order", algorithm: :concurrently
    end
  end
end
