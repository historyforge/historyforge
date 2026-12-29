# frozen_string_literal: true

class PersonSearch < SearchQueryBuilder
  NAME_PART_FILTERS = { 'names_first_name' => 'first_name', 'names_last_name' => 'last_name' }.freeze

  def self.generate(params: {}, user: nil, creator_scope: nil)
    new user:,
        creator_scope:,
        entity_class: Person,
        s: params[:s],
        f: params[:f],
        g: params[:g],
        from: params[:from],
        to: params[:to],
        sort: params[:sort],
        scope: params[:scope]
  end

  attr_accessor :scope

  def entity_class
    Person
  end

  # @return [Array<Person>] Records in search order, with matching name and census projections when selected.
  def results
    scoped.to_a
  end

  memoize :results

  # Preloading names and localities and projecting Census IDs leave one row
  # per person. Grouping those rows prevents an ordered index scan with LIMIT.
  # @return [ActiveRecord::Relation] The ordered search with the requested page and columns.
  def scoped
    deduplicate = !unrestricted_name_order?
    builder.preload(:names) unless navigation
    builder.group("people.id") if deduplicate
    builder.offset(from) if from
    builder.limit(to.to_i - from.to_i) if from && to
    builder.uncensused if uncensused?
    builder.photographed if photographed?
    add_census_record_links unless navigation
    add_see_names
    add_sorts
    scope_to_locality if Current.locality_id && !s.key?("localities_id_in")
    builder.preload(:localities) if f.include?("locality_ids") && !navigation
    builder.scoped.distinct(deduplicate)
  end

  memoize :scoped

  # Only the unrestricted primary-name order matches index_people_on_name_order.
  # Session criteria and the current locality apply even when the URL is bare.
  # @return [Integer, nil] The requested neighbor with wraparound, or nil outside the search.
  def adjacent_record_id(record_id, neighbor_key)
    return super unless unrestricted_name_order?

    People::NameOrder.neighbor_id(record_id, neighbor_key)
  end

  # Finds neighbors in the full filtered grid, keeping the first matching name for each person.
  # @param record_id [Integer] The current person's ID.
  # @return [Hash, nil] Adjacent person IDs with wraparound, or nil when the person is outside the results.
  def adjacent_record_ids(record_id)
    @navigation = true
    # Keep the joined rows available so navigation can take each person's first
    # matching sort key, including when several names matched the filter.
    relation = scoped.except(:group, :limit, :offset).distinct(false)
    deduplicate = relation.joins_values.any? || relation.left_outer_joins_values.any?
    SearchNavigationNeighbors.new(relation, deduplicate:).call(record_id)
  end

  # @return [Integer] People across all pages, counting multiple matching names only once.
  def count
    return entity_class.count if unrestricted_name_order?

    entity_class.where(id: unpaginated_scope.select("people.id")).count
  end

  def scope_to_locality
    builder.joins(:localities)
    builder.where(localities_people: { locality_id: Current.locality_id })
  end

  def add_census_record_links
    builder.select "people.*"
    CensusYears.each do |year|
      next unless f.include?("census#{year}")

      add_census_record_link(year)
    end
  end

  private def add_census_record_link(year)
    builder.select(census_record_link(year).as("census#{year}"))
  end

  private def census_record_link(year)
    table = CensusRecord.for_year(year).table_name
    Arel.sql("(select array_agg(#{table}.id order by #{table}.id) from #{table} where person_id=people.id)")
  end

  def add_see_names
    return unless has_names_joined?

    builder.group("person_names.id")
    builder.select(builder.scoped.select_values, "person_names.first_name as matched_first_name, person_names.last_name as matched_last_name") unless navigation
  end

  def see_names?
    return false unless has_names_joined?

    unpaginated_scope.where.not(person_names: { last_name: [nil, ""] })
                     .where("(person_names.first_name, person_names.last_name) IS DISTINCT FROM (people.first_name, people.last_name)")
                     .exists?
  end

  def add_sorts
    orders = sort_columns.flat_map { |column, direction| orders_for(column, direction) }
    orders = orders_for('name', 'asc') if orders.empty?
    builder.order(*orders, Person.arel_table[:id].asc)
  end

  def default_fields
    %w[name sex race birth_year death_year pob]
  end

  def all_fields
    default_fields + %w[locality_ids description] + CensusYears.map { |year| "census#{year}" }
  end

  def uncensused?
    @scope == "uncensused"
  end

  def photographed?
    @scope == "photographed"
  end

  def has_names_joined?
    relation = builder.scoped
    (relation.joins_values + relation.left_outer_joins_values).any? do |join|
      join == :names || (join.respond_to?(:reflections) && join.reflections.any? { |reflection| reflection.name == :names })
    end
  end

  private

  # Restored criteria and locality can restrict a search even on a bare URL.
  def unrestricted_name_order?
    return false if active? || scope.present? || Current.locality_id

    ordering = sort_columns
    ordering.empty? || ordering == [['name', 'asc']]
  end

  def orders_for(column, direction)
    sort_expressions(column).map { |expression| expression.public_send(direction) }
  end

  def sort_expressions(column)
    return name_sort_expressions if column == 'name'
    return [Person.arel_table[column]] if entity_class.column_names.include?(column)

    year = CensusYears::YEARS.find { |census_year| column == "census#{census_year}" }
    return [] unless year
    return [census_record_link(year)] if navigation

    add_census_record_link(year) unless f.include?(column)
    [Arel.sql(column)]
  end

  def name_sort_expressions
    matched = has_names_joined?
    table = matched ? PersonName.arel_table : Person.arel_table
    parts = matched ? %w[last_name first_name] : People::NameOrder::PARTS
    parts.map do |part|
      expression = People::NameOrder.expression(table, part)
      next expression if navigation

      key = "sortable_#{part}"
      builder.select(expression.as(key))
      Arel::Nodes::UnqualifiedColumn.new(table[key])
    end
  end

  def filter_column(field)
    return 'name' if NAME_PART_FILTERS.key?(field)

    case field
    when 'localities_id' then 'locality_ids'
    when 'name_fuzzy' then 'name'
    else field
    end
  end

  def unpaginated_scope
    scoped.unscope(:select, :group, :order, :limit, :offset).distinct(false)
  end

  def ransack_params
    Person.race_filter_params(super)
  end
end
