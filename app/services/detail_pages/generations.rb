# frozen_string_literal: true

module DetailPages
  # PostgreSQL owns the validity of cached HTML. Preserve nested installation
  # identities and key boundaries when encoding the ordered generation keys.
  module Generations
    # A second cold reader may have populated a missing marker since SELECT.
    # Return its token and deadline unchanged, replacing only expired rows.
    RENEW_EXPIRED = Arel.sql(<<~SQL.squish)
      token = CASE WHEN detail_page_generations.expires_at <= statement_timestamp()
                   THEN excluded.token ELSE detail_page_generations.token END,
      expires_at = CASE WHEN detail_page_generations.expires_at <= statement_timestamp()
                        THEN excluded.expires_at ELSE detail_page_generations.expires_at END
    SQL

    # @param keys [Array<Array>] Installation and document scopes in version order.
    # @return [Array<String>, nil] UUIDs in input order, or nil for a cold HEAD.
    def self.fetch(keys, read_only: false)
      names = keys.map(&:to_json)
      found = lookup(names)
      missing = names.uniq - found.keys
      if missing.any?
        return if read_only

        # Bulk upserts bypass model callbacks. Each candidate needs its own
        # token, including expired rows replaced through EXCLUDED.token.
        rows = missing.sort.map { |key| { key:, token: SecureRandom.uuid } }
        result = DetailPageGeneration.upsert_all(rows, on_duplicate: RENEW_EXPIRED, returning: %w[key token])
        found.merge!(result.rows.to_h)
      end
      found.fetch_values(*names)
    end

    # No row means no valid HTML. Invalidating an uncached record is a no-op.
    # @return [Integer] Number of existing markers removed.
    def self.expire(keys)
      DetailPageGeneration.where(key: keys.map(&:to_json)).delete_all
    end

    # @return [Integer] Expired rows reclaimed across all cache families.
    def self.cleanup
      DetailPageGeneration.where('expires_at <= statement_timestamp()').delete_all
    end

    # A concurrent edit must be observable even within the same Rails request.
    # Use one prepared query for the two or four scopes on a warm read.
    def self.lookup(names)
      binds = names.map { |name| ActiveRecord::Relation::QueryAttribute.new('key', name, ActiveRecord::Type::String.new) }
      placeholders = binds.each_index.map { |i| "$#{i + 1}" }.join(', ')
      sql = "SELECT key, token FROM detail_page_generations WHERE key IN (#{placeholders}) AND expires_at > statement_timestamp()"
      DetailPageGeneration.uncached do
        DetailPageGeneration.with_connection do |connection|
          connection.select_all(sql, 'Detail page generations', binds, preparable: true).rows.to_h
        end
      end
    end
    private_class_method :lookup
  end
end
