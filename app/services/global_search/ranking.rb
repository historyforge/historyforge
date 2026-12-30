# frozen_string_literal: true

module GlobalSearch
  # Rank whole documents by weighted cover density. Only aliases and
  # addresses can repeat a destination within their branch of the query.
  class Ranking
    ORDER = 'score DESC, result_type, result_id, source_type, source_id'
    BEST = 'result_type, result_id, score DESC, source_type, source_id'

    # @param filter [String, nil] Public destination key, "census" for every
    #   public schedule, or nil to search across all record types.
    def initialize(filter: nil)
      @filter = filter
      @schedules = Documents::Census::WORK_FIELDS.keys.to_h do |type|
        [type, CensusRecords::PublicAccess.new(CensusRegistry.find(type))]
      end
    end

    # @return [Hash{String => String}] Selectable destinations and public labels.
    def filters
      choices = { 'person' => 'People', 'building' => 'Buildings', 'photograph' => 'Photographs' }
      schedules = public_schedules
      choices['census'] = 'All census years' if schedules.any?
      choices.merge(schedules.transform_values { |access| access.definition.name })
    end

    # @return [Array<CensusDefinition>] Enabled census destinations in this search.
    def census_definitions
      public_schedules.filter_map do |key, access|
        access.definition if @filter.nil? || @filter == 'census' || @filter == key
      end
    end

    # Apply narrowing to destinations so evidence such as historical addresses
    # and name variants stays eligible before ranking and pagination.
    # @return [ActiveRecord::Relation] The allowlist for this installation.
    def public_documents
      enabled = public_schedules.keys
      visible = SearchDocument.where(source_type: %w[person person_name photograph] + enabled)
                              .or(SearchDocument.public_buildings)
      return visible if @filter.nil?
      raise Terms::Invalid, 'Choose an available record type.' unless filters.key?(@filter)

      visible.where(result_type: @filter == 'census' ? enabled : @filter)
    end

    # @param query [String] Compiled by Terms.
    # @return [Array<SearchDocument>] Winning identities and scores including lookahead.
    def winners(query, offset:, limit:, names: nil)
      SearchDocument.find_by_sql(winner_sql(query, offset:, limit:, names:))
    end

    # @param names [NamePrefixes, nil] Restrict partial matches before ranking and pagination.
    # @return [String] Quoted statement shared by live search and the benchmark's EXPLAIN.
    def winner_sql(query, offset:, limit:, names: nil)
      statement = sql(candidates(names))
      SearchDocument.sanitize_sql_array([statement, { query:, depth: offset + limit, offset:, limit: }])
    end

    # @return [ActiveRecord::Relation] Public scope before scoring. A prefix
    #   query additionally requires evidence from one recorded spelling.
    def candidates(names)
      names ? names.restrict(public_documents, public_schedules) : public_documents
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

    def public_schedules
      @schedules.select { |_, access| access.public? }
    end

    # Each branch contributes its best K distinct destinations. Any discarded
    # destination already trails K different results in its own branch. Merge
    # duplicates again before OFFSET. Inlining lets PostgreSQL filter before
    # scoring and use a bounded sort for broad matches on direct documents.
    def sql(documents)
      <<~SQL
        WITH matches AS NOT MATERIALIZED (
          SELECT result_type, result_id, source_type, source_id,
                 ts_rank_cd(search_vector, :query::tsquery) AS score
          FROM (#{documents.to_sql}) AS visible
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
