# frozen_string_literal: true

module CensusRecords
  # Checks if the system only has data for a single census year.
  # Returns true if at most one census year has any records.
  #
  # Used to determine if cross-census operations (like matching people across
  # multiple censuses) are possible, or if it's safe to auto-generate person
  # records without risk of duplicates across census years.
  module OnlyOneCensusYear
    # @return [Boolean] Whether fewer than two census tables contain any records.
    #   Unreviewed records and records in censuses hidden by settings still count.
    def self.call
      CensusRecord.with_connection do |connection|
        populated_censuses = CensusYears.map do |year|
          table = connection.quote_table_name(CensusYears.class_for(year).table_name)
          "SELECT 1 WHERE EXISTS (SELECT 1 FROM #{table})"
        end

        # Each populated table emits one row. PostgreSQL can stop when it
        # finds a second row, and all checks use the same database snapshot.
        connection.select_value(<<~SQL, 'Populated census check')
          SELECT NOT EXISTS (
            #{populated_censuses.join("\n    UNION ALL\n    ")}
            OFFSET 1
          )
        SQL
      end
    end
  end
end
