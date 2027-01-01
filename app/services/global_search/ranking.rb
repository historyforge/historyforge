# frozen_string_literal: true

module GlobalSearch
  # Rank whole documents by weighted cover density. Only aliases and
  # addresses can repeat a destination within their branch of the query.
  class Ranking
    ORDER = 'score DESC, result_type, result_id, source_type, source_id'
    BEST = 'result_type, result_id, score DESC, source_type, source_id'

    # @return [Ability] Read policy shared with locality and gallery lookups.
    attr_reader :ability

    # @param user [User, nil] Signed-in visitor, or nil for anonymous access.
    # @param filter [String, nil] Destination key, "census" for all available schedules, or nil for all types.
    # @param locality_id [Integer, nil] Picker selection, or nil for all localities.
    def initialize(user: nil, filter: nil, locality_id: nil)
      @ability = Ability.new(user)
      @locality = LocalityScope.new(locality_id, ability) if locality_id
      @filter = filter
      years = CensusYears.visible_to_user(user)
      definitions = Documents::Census::WORK_FIELDS.keys.map { |type| CensusRegistry.find(type) }
      @schedules = definitions.select { |definition| years.include?(definition.year) }.index_by(&:id)
    end

    # @return [Hash{String => String}] Destinations available to this visitor.
    def filters
      choices = { 'person' => 'People', 'building' => 'Buildings', 'photograph' => 'Photographs' }
      choices['census'] = 'All census years' if @schedules.any?
      choices.merge(@schedules.transform_values(&:name))
    end

    # @return [Array<CensusDefinition>] Enabled census destinations in this search.
    def census_definitions
      @schedules.values.select { |definition| @filter.nil? || @filter == 'census' || @filter == definition.id }
    end

    # Authorize each destination in the same statement as the vector match.
    # CASE probes only the matching table, including for names and addresses.
    # @return [ActiveRecord::Relation] Readable documents before ranking or pagination.
    def visible_documents
      document = SearchDocument.arel_table
      visible = Arel::Nodes::Case.new(document[:result_type])
      destination_types.each do |type|
        records = scope(type)
        id = records.model.arel_table[:id]
        visible.when(type).then(records.where(id.eq(document[:result_id])).select(id).arel.exists)
      end
      SearchDocument.where(visible.else(false))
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

    # @return [ActiveRecord::Relation] Authorized scope before scoring. A prefix
    #   query additionally requires evidence from one recorded spelling.
    def candidates(names)
      names ? names.restrict(visible_documents, @schedules) : visible_documents
    end

    # @return [ActiveRecord::Relation] Same live access for matching and loading winners.
    def scope(type)
      model = case type
              when 'person' then Person
              when 'building' then Building
              when 'photograph' then Photograph
              else @schedules.fetch(type).model
              end
      records = model.accessible_by(ability, :read)
      @locality ? @locality.restrict(records) : records
    end

    private

    def destination_types
      return filters.keys - ['census'] unless @filter
      raise Terms::Invalid, 'Choose an available record type.' unless filters.key?(@filter)

      @filter == 'census' ? @schedules.keys : [@filter]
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
