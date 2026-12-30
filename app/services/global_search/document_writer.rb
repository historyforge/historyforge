# frozen_string_literal: true

module GlobalSearch
  # Synchronizes only the source keys changed by the caller. The caller owns
  # the source row locks until commit, including for deletes and unpublishing.
  class DocumentWriter
    # @param source_type [String] Permanent key accepted by DocumentRegistry.
    # @param ids [Array<Integer>] Persisted source IDs. An empty batch does nothing.
    # @return [void]
    # @raise [ArgumentError] for malformed IDs
    # @raise [ActiveRecord::ActiveRecordError] outside the source transaction
    # @raise [ActiveRecord::StatementInvalid] on database failure, aborting that transaction
    def self.refresh(source_type, ids:)
      projection = DocumentRegistry.fetch(source_type)
      raise ArgumentError, 'Expected an array of integer source IDs' unless ids.is_a?(Array) && ids.all?(Integer)

      return if ids.empty?

      ApplicationRecord.with_connection do |connection|
        lock_for_refresh(connection)
        documents = projection.documents.where(id: ids)
        binds = [source_type, "{#{ids.join(',')}}"]
        connection.exec_query(synchronize_sql(documents), 'Refresh search documents', binds)
      end
    end

    def self.lock_for_refresh(connection)
      unless connection.transaction_open?
        raise ActiveRecord::ActiveRecordError, 'Refresh search documents inside the source transaction'
      end

      # Take the normal writer lock before reading sources. If a rebuild
      # holds an exclusive writer lock, the following statement gets a fresh
      # READ COMMITTED snapshot after the rebuild finishes.
      connection.execute('LOCK TABLE search_documents IN ROW EXCLUSIVE MODE')
    end
    private_class_method :lock_for_refresh

    # Both operations see the same eligible rows. A missing row removes only
    # its requested key. An unchanged document avoids a heap and GIN rewrite.
    def self.synchronize_sql(documents)
      <<~SQL
        WITH eligible AS MATERIALIZED (#{documents.to_sql}),
        removed AS (
          DELETE FROM search_documents AS stale
          WHERE stale.source_type = $1
            AND stale.source_id = ANY($2::bigint[])
            AND NOT EXISTS (
              SELECT 1 FROM eligible WHERE eligible.source_id = stale.source_id
            )
        )
        INSERT INTO search_documents AS stored
          (source_type, source_id, result_type, result_id, search_vector)
        SELECT source_type, source_id, result_type, result_id, search_vector
        FROM eligible ORDER BY source_id
        ON CONFLICT (source_type, source_id) DO UPDATE SET
          result_type = excluded.result_type,
          result_id = excluded.result_id,
          search_vector = excluded.search_vector
        WHERE (stored.result_type, stored.result_id, stored.search_vector)
          IS DISTINCT FROM (excluded.result_type, excluded.result_id, excluded.search_vector)
      SQL
    end
    private_class_method :synchronize_sql
  end
end
