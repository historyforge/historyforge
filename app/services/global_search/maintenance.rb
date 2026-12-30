# frozen_string_literal: true

module GlobalSearch
  # Compare one explicitly named source or the entire dedicated index.
  # Resolve all definitions before taking the rebuild lock.
  class Maintenance
    # @param source_type [String, nil] Permanent source key, or nil for all.
    # @raise [KeyError] if any requested projection is unavailable
    def initialize(source_type = nil)
      @source_type = source_type
      types = source_type.nil? ? DocumentRegistry.source_types : [source_type]
      @projections = types.map { |type| DocumentRegistry.fetch(type) }
    end

    # Recompute every eligible vector but write only the differences. Readers
    # keep seeing the previous committed index. Never queue behind a writer.
    # @return [Integer] Count of inserted, updated and removed documents combined.
    # @raise [ActiveRecord::LockWaitTimeout] if a writer already holds the table
    def rebuild
      ApplicationRecord.transaction(requires_new: true) do
        ApplicationRecord.with_connection do |connection|
          connection.execute('LOCK TABLE search_documents IN SHARE ROW EXCLUSIVE MODE NOWAIT')
          connection.exec_query(rebuild_sql(connection), 'Rebuild search documents').rows.sole.first
        end
      end
    end

    # @return [Array<Hash>] Source, problem, count and one example ID per
    #   discrepancy group. An empty result means the index matches its sources.
    def verify
      ApplicationRecord.with_connection do |connection|
        connection.select_all(<<~SQL, 'Verify search documents').to_a
          WITH differences AS (#{differences_sql(connection)})
          SELECT source_type, problem, count(*) AS count, min(source_id) AS example_id
          FROM differences GROUP BY source_type, problem ORDER BY source_type, problem
        SQL
      end
    end

    private

    def expected_sql
      @projections.map { |projection| projection.documents.to_sql }.join("\nUNION ALL\n")
    end

    def stored_sql(connection)
      restriction = "WHERE source_type = #{connection.quote(@source_type)}" unless @source_type.nil?
      "SELECT * FROM search_documents #{restriction}"
    end

    # One statement snapshot includes keys present on only one side. Restrict
    # both sides before joining so a scoped rebuild cannot remove other types.
    def differences_sql(connection)
      <<~SQL
        SELECT source_type, source_id, expected.result_type, expected.result_id, expected.search_vector,
               CASE WHEN expected.source_id IS NULL THEN 'extra'
                    WHEN stored.source_id IS NULL THEN 'missing'
                    ELSE 'changed' END AS problem
        FROM (#{expected_sql}) AS expected
        FULL JOIN (#{stored_sql(connection)}) AS stored USING (source_type, source_id)
        WHERE (expected.result_type, expected.result_id, expected.search_vector)
          IS DISTINCT FROM (stored.result_type, stored.result_id, stored.search_vector)
      SQL
    end

    def rebuild_sql(connection)
      <<~SQL
        WITH differences AS MATERIALIZED (#{differences_sql(connection)}),
        removed AS (
          DELETE FROM search_documents AS stored USING differences AS d
          WHERE d.problem = 'extra' AND stored.source_type = d.source_type AND stored.source_id = d.source_id
        ),
        written AS (
          INSERT INTO search_documents (source_type, source_id, result_type, result_id, search_vector)
          SELECT source_type, source_id, result_type, result_id, search_vector
          FROM differences WHERE problem IN ('missing', 'changed')
          ON CONFLICT (source_type, source_id) DO UPDATE SET
            result_type = excluded.result_type, result_id = excluded.result_id, search_vector = excluded.search_vector
        )
        SELECT count(*) FROM differences
      SQL
    end
  end
end
