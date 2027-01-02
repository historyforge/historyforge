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
    # @param names [NamePrefixes, nil] Restrict partial matches before ranking.
    # @return [ActiveRecord::Relation<SearchDocument>] One winning source per destination.
    def winners(query, names: nil)
      statement = SearchDocument.sanitize_sql_array([sql(candidates(names)), { query: }])
      SearchDocument.from("(#{statement}) AS search_documents").order(Arel.sql(ORDER))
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

    # Separate direct and child scans let PostgreSQL choose plans for each
    # branch. Deduplicate their union before the outer window counts results.
    def sql(documents)
      <<~SQL
        WITH matches AS NOT MATERIALIZED (
          SELECT result_type, result_id, source_type, source_id,
                 ts_rank_cd(search_vector, :query::tsquery) AS score
          FROM (#{documents.to_sql}) AS visible
          WHERE search_vector @@ :query::tsquery
        ), candidates AS (
          SELECT * FROM matches WHERE source_type = result_type
          UNION ALL
          SELECT * FROM matches WHERE source_type <> result_type
        )
        SELECT DISTINCT ON (result_type, result_id) * FROM candidates ORDER BY #{BEST}
      SQL
    end
  end
end
