# frozen_string_literal: true

module DetailPages
  # A read-only view of live generation tokens for one oversized FileStore scan.
  # Invalidating a marker retires its UUID permanently, at every scope.
  class GenerationSnapshot
    BATCH_SIZE = 4096
    UUID_BYTES = 16
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

    # @return [GenerationSnapshot] Packed UUIDs in PostgreSQL byte order.
    #   Close the cursor and release the connection before scanning files.
    def self.load
      tokens = String.new(encoding: Encoding::BINARY)
      DetailPageGeneration.uncached do
        DetailPageGeneration.with_connection do |db|
          db.transaction do
            db.execute(<<~SQL)
              DECLARE cleanup_generations NO SCROLL CURSOR FOR
              SELECT token FROM detail_page_generations
              WHERE expires_at > statement_timestamp() ORDER BY token
            SQL
            loop do
              batch = db.select_values("FETCH FORWARD #{BATCH_SIZE} FROM cleanup_generations")
              batch.each { |uuid| tokens << [uuid.delete('-')].pack('H*') }
              break if batch.size < BATCH_SIZE
            end
            db.execute('CLOSE cleanup_generations')
          end
        end
      end
      new(tokens.freeze)
    end

    def initialize(tokens)
      @tokens = tokens
    end

    # @param version [String, nil] DetailPages::Cache::Entry version including
    #   the trailing settings fingerprint. Unknown formats retain normal priority.
    # @return [Boolean] Whether at least one recognized generation has retired.
    def invalidated?(version)
      return false unless version.is_a?(String)

      parts = version.split('/', -1)
      return false unless [3, 5].include?(parts.size) && parts.pop.match?(/\A[0-9a-f]{64}\z/)
      return false unless parts.all? { |part| UUID.match?(part) }

      parts.any? { |uuid| !live?(uuid) }
    end

    private

    def live?(uuid)
      token = [uuid.delete('-')].pack('H*')
      (0...(@tokens.bytesize / UUID_BYTES)).bsearch do |index|
        token <=> @tokens.byteslice(index * UUID_BYTES, UUID_BYTES)
      end
    end
  end
end
