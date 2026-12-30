# frozen_string_literal: true

module GlobalSearch
  # Rank whole documents by weighted cover density. Only aliases and
  # addresses can repeat a destination within their branch of the query.
  class Ranking
    ORDER = 'score DESC, result_type, result_id, source_type, source_id'
    BEST = 'result_type, result_id, score DESC, source_type, source_id'

    def initialize
      @schedules = Documents::Census::WORK_FIELDS.keys.to_h do |type|
        [type, CensusRecords::PublicAccess.new(CensusRegistry.find(type))]
      end
    end

    # @return [ActiveRecord::Relation] The allowlist for this installation.
    def public_documents
      enabled = @schedules.select { |_, access| access.public? }.keys
      SearchDocument.where(source_type: %w[person person_name photograph] + enabled)
                    .or(SearchDocument.public_buildings)
    end

    # @param query [String] Compiled by Terms.
    # @return [Array<SearchDocument>] Winning identities and scores including lookahead.
    def winners(query, offset:, limit:)
      SearchDocument.find_by_sql(winner_sql(query, offset:, limit:))
    end

    # @return [String] Quoted statement shared by live search and the benchmark's EXPLAIN.
    def winner_sql(query, offset:, limit:)
      SearchDocument.sanitize_sql_array([sql, { query:, depth: offset + limit, offset:, limit: }])
    end

    # @return [ActiveRecord::Relation] Live public lookup for a winning destination.
    def scope(type)
      case type
      when 'person' then Person.accessible_by(Ability.new(nil), :read)
      when 'building' then Building.accessible_by(Ability.new(nil), :read)
      when 'photograph' then Photograph.accessible_by(Ability.new(nil), :read)
      else @schedules.fetch(type).scope
      end
    end

    private

    # Each branch contributes its best K distinct destinations. Any discarded
    # destination already trails K different results in its own branch. Merge
    # duplicates again before OFFSET. Inlining lets PostgreSQL filter before
    # scoring and use a bounded sort for broad matches on direct documents.
    def sql
      <<~SQL
        WITH matches AS NOT MATERIALIZED (
          SELECT result_type, result_id, source_type, source_id,
                 ts_rank_cd(search_vector, :query::tsquery) AS score
          FROM (#{public_documents.to_sql}) AS visible
          WHERE search_vector @@ :query::tsquery
        ), children AS (
          SELECT DISTINCT ON (result_type, result_id) *
          FROM matches WHERE source_type <> result_type ORDER BY #{BEST}
        ), candidates AS (
          (SELECT * FROM matches WHERE source_type = result_type ORDER BY #{ORDER} LIMIT :depth)
          UNION ALL
          (SELECT * FROM children ORDER BY #{ORDER} LIMIT :depth)
        ), winners AS (
          SELECT DISTINCT ON (result_type, result_id) * FROM candidates ORDER BY #{BEST}
        )
        SELECT * FROM winners ORDER BY #{ORDER} LIMIT :limit OFFSET :offset
      SQL
    end
  end
end
