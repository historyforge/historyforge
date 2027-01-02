# frozen_string_literal: true

module GlobalSearch
  # Probe the existing GIN index for one edit to one word. Each alternative
  # must occur in a readable document matching the rest of the visitor's query.
  class Suggestions
    LIMIT = 3
    DOCUMENT_LIMIT = 24
    SUPPORT_LIMIT = 12
    LETTERS = ('a'..'z').to_a.freeze

    def initialize(ranking)
      @ranking = ranking
    end

    # @return [Array<String>] Complete replacement queries, never automatic corrections.
    def call(text, terms)
      parts = text.split
      return [] unless editable?(parts, terms)

      candidates = groups(parts, terms)
      return [] if candidates.empty?

      rows = ApplicationRecord.connection.exec_query(sql, 'Public spelling suggestions', [candidates.to_json])
      rows.map { |row| correction(parts.dup, row.fetch('idx'), row.fetch('word')) }
    end

    private

    # An edit must replace exactly the same token in the query and the link.
    def editable?(parts, terms)
      parts.size.between?(1, 4) && parts.all? { |part| part.match?(/\A[[:alnum:]]+\.?\z/) } &&
        parts.map { |part| part.delete_suffix('.').downcase } == terms.tokens
    end

    def correction(parts, index, word)
      parts[index] = parts.fetch(index).match?(/\A[[:upper:]]/) ? word.capitalize : word
      parts.join(' ')
    end

    def groups(parts, terms)
      parts.each_index.filter_map do |index|
        word = parts[index].downcase
        next unless word.match?(/\A[a-z]{4,14}\z/)

        next unless terms.spelling_pattern(index, word).include?('?')

        words = edits(word)
        streets = (words & AddressTerms::COMPONENTS).index_with { |part| terms.spelling_pattern(index, part) }
        { idx: index, pattern: terms.spelling_pattern(index), streets:, words: }
      end
    end

    def edits(word)
      deletions = remove_one(word)
      changes = deletions.flat_map.with_index { |shorter, i| insertions(shorter, i) }
      additions = (0..word.size).flat_map { |i| insertions(word, i) }
      (transpositions(word) + deletions + changes + additions).uniq - [word]
    end

    def remove_one(word)
      word.size.times.map { |i| word[0...i] + word[i + 1..] }
    end

    def transpositions(word)
      (0...word.size - 1).map { |i| word.dup.tap { |s| s[i, 2] = s[i, 2].reverse } }
    end

    def insertions(word, index)
      LETTERS.map { |letter| word.dup.insert(index, letter) }
    end

    def witnesses
      DocumentRegistry.source_types.map do |key|
        witness = DocumentRegistry.fetch(key).spelling_witness
        "WHEN #{ApplicationRecord.connection.quote(key)} THEN EXISTS (#{witness.to_sql})"
      end.join(' ')
    end

    # Each lateral probe can use GIN before checking raw text. Cap the
    # popularity bonus so common alternatives need only a few witnesses.
    def sql
      <<~SQL
        WITH edits AS MATERIALIZED (
          SELECT idx, word, priority,
                 replace(coalesce(streets ->> word, pattern), '?', CASE WHEN stem = '' OR stem = word THEN word
                        ELSE '(' || word || ':AC | ' || stem || ':BD)' END)::tsquery AS query
          FROM jsonb_to_recordset($1) AS sets(idx int, pattern text, streets jsonb, words jsonb)
          CROSS JOIN LATERAL jsonb_array_elements_text(words) WITH ORDINALITY AS variants(word, priority)
          CROSS JOIN LATERAL (SELECT coalesce((ts_lexize('english_stem', word))[1], '') AS stem) AS english
        )
        SELECT idx, word FROM edits
        CROSS JOIN LATERAL (
          SELECT 1 FROM (
            SELECT source_type, source_id, result_id FROM (#{@ranking.visible_documents.to_sql}) AS allowed
            WHERE search_vector @@ edits.query LIMIT #{DOCUMENT_LIMIT}
          ) AS visible
          WHERE CASE visible.source_type #{witnesses} ELSE false END
          LIMIT #{SUPPORT_LIMIT}
        ) AS proof
        GROUP BY idx, word, priority
        ORDER BY count(*) DESC, priority, idx, word LIMIT #{LIMIT}
      SQL
    end
  end
end
