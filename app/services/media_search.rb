# frozen_string_literal: true

# Adds the viewer's readable building terms to live media searches.
class MediaSearch
  TEXT_FILTERS = %w[full_text_search name_cont].freeze

  # Ransack invokes the allowlisted model scopes on its relation. Attach the
  # viewer's search policy to that relation without making it a request argument.
  module ViewerScopes
    attr_writer :media_search

    def full_text_search(term)
      @media_search.full_text(self, term)
    end

    def name_cont(term)
      @media_search.names(self, term)
    end
  end

  # @return [Boolean] Whether the text filters are scalar strings from a search form.
  def self.valid_filters?(params)
    return true unless params

    params.keys.none? do |key|
      name = key.to_s
      filter = name.split('(', 2).first
      TEXT_FILTERS.include?(filter) && (name != filter || !params[key].is_a?(String))
    end
  end

  # @param records [ActiveRecord::Relation] Readable media, scoped to any route parent.
  # @param params [ActionController::Parameters, nil] Ransack filters for the index.
  # @param ability [Ability] The viewer's building read permissions.
  # @return [Ransack::Search] The search used for results and the index form.
  def self.ransack(records, params, ability:)
    scoped = records.extending(ViewerScopes)
    scoped.media_search = new(Building.accessible_by(ability, :read))
    scoped.ransack(params)
  end

  # @return [MediaSearch] Search using publicly readable building terms.
  def self.for_public
    new(Building.accessible_by(Ability.new(nil), :read))
  end

  # @param buildings [ActiveRecord::Relation<Building>] Buildings whose names and addresses may participate.
  def initialize(buildings)
    @buildings = buildings
  end

  # @return [ActiveRecord::Relation] Prefix matches ranked by PostgreSQL full-text relevance.
  def full_text(records, text)
    return records.none unless text.is_a?(String) && text.present?

    query = prefix_query(records.klass, text)
    media_table = records.klass.quoted_table_name
    document = "to_tsvector('simple', concat_ws(' | ', #{media_table}.searchable_text, media_building_terms.document))"
    building_text = building_documents(records.klass)
    join = <<~SQL.squish
      LEFT JOIN (#{building_text.to_sql}) AS media_building_terms ON media_building_terms.asset_id = #{media_table}.id
    SQL
    records.joins(join).where("#{document} @@ (#{query})")
           .order(Arel.sql("ts_rank(#{document}, (#{query}), 0) DESC"))
           .order(records.klass.arel_table[:id].asc)
  end

  # @return [ActiveRecord::Relation] Narratives with a matching Person name or readable Building name.
  def names(records, text)
    return records.none unless text.is_a?(String) && text.present?

    pattern = "%#{records.klass.sanitize_sql_like(text)}%"
    narratives = records.klass.unscoped
    ids = narratives.arel_table[:id]
    people_matches = narratives.joins(people: :names).where('person_names.searchable_name ILIKE ?', pattern).select(ids)
    building_matches = narratives.joins(:buildings).merge(@buildings)
                                 .where(Building.arel_table[:name].matches(pattern)).select(ids)
    records.where(id: people_matches).or(records.where(id: building_matches))
  end

  private

  # Aggregate the distinct links in one query, with a single search document per asset.
  def building_documents(model)
    association = model.reflect_on_association(:buildings)
    links = Arel::Table.new(association.join_table)
    pairs = links.project(links[association.foreign_key].as('asset_id'),
                          links[association.association_foreign_key].as('building_id'))
                 .distinct.as('media_building_links')
    buildings = Building.arel_table
    link_join = buildings.join(pairs).on(pairs[:building_id].eq(buildings[:id]))
    @buildings.joins(link_join.join_sources).group(pairs[:asset_id]).select(pairs[:asset_id], Arel.sql(<<~SQL.squish))
      concat_ws(' | ',
        string_agg(buildings.name, ' | ' ORDER BY buildings.id),
        string_agg((
          SELECT string_agg(concat_ws(' ', house_number, prefix, name, suffix, city), ' | ' ORDER BY id)
          FROM addresses WHERE addresses.building_id = buildings.id
        ), ' | ' ORDER BY buildings.id)
      ) AS document
    SQL
  end

  # Mirrors pg_search's default simple dictionary, prefix matching and word conjunction.
  # Each quoted lexeme treats punctuation as search text rather than tsquery syntax.
  def prefix_query(model, text)
    model.with_connection do |connection|
      text.split.map do |word|
        lexeme = "' #{word.gsub(/['?\\:]/, ' ')} ':*"
        "to_tsquery('simple', #{connection.quote(lexeme)})"
      end.join(' && ')
    end
  end
end
