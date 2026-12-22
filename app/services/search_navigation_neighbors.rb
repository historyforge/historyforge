# frozen_string_literal: true

# Finds a record's immediate neighbors in an ordered search.
class SearchNavigationNeighbors
  # @param relation [ActiveRecord::Relation] The unpaginated search, ordered by
  #   individual Arel terms with a primary-key tie breaker.
  # @param deduplicate [Boolean] Keep the first matching row in search order for each ID.
  def initialize(relation, deduplicate: false)
    @orders = relation.order_values.map { |order| with_null_placement(order) }
    @deduplicate = deduplicate
    @id = relation.klass.arel_table[:id]
    @candidates = relation.except(:order).reselect(id, *sort_keys)
  end

  # @param record_id [Integer] The record currently being viewed.
  # @return [Hash, nil] Adjacent IDs, wrapping at the ends of the result set.
  #   If the current row is outside the search, returns nil.
  def call(record_id)
    candidates.klass.with_connection do |connection|
      connection.select_one(navigation_sql(record_id), 'Search navigation')&.symbolize_keys
    end
  end

  private

  attr_reader :candidates, :orders, :id, :deduplicate

  def with_null_placement(order)
    return order unless order.is_a?(Arel::Nodes::Ascending) || order.is_a?(Arel::Nodes::Descending)

    order.ascending? ? order.nulls_last : order.nulls_first
  end

  def sort_keys
    orders.each_with_index.map { |order, index| order.expr.expr.as("sort_#{index}") }
  end

  def navigation_sql(record_id)
    anchor = candidates.where(id.eq(record_id))
    anchor = anchor.order(*orders).limit(1) if deduplicate
    # Both neighbor lookups reference candidates. A plain CTE shares the work
    # across them and uses syntax supported by PostgreSQL versions before 12.
    <<~SQL
      WITH candidates AS (#{candidate_sql}), anchor AS (#{anchor.to_sql})
      SELECT #{neighbor_query(orders.map(&:reverse))} AS previous_id,
             #{neighbor_query(orders)} AS next_id
      FROM anchor
    SQL
  end

  # Select the sort keys from the first occurrence of each ID. Independent
  # minima per key could combine values from different names or addresses.
  def candidate_sql
    return candidates.to_sql unless deduplicate

    matches = Arel::Table.new(:matches)
    matches.project(matches[Arel.star])
           .from(Arel.sql("(#{candidates.to_sql}) AS matches"))
           .distinct_on(matches[:id])
           .order(matches[:id], *orders_on(matches, orders)).to_sql
  end

  def orders_on(table, orderings)
    orderings.each_with_index.map do |order, index|
      order.class.new(order.expr.class.new(table["sort_#{index}"]))
    end
  end

  # Prefer the nearest row in this direction. At an edge, take the first row
  # in the same ordering to wrap to the opposite end of the filtered results.
  def neighbor_query(orderings)
    rows = Arel::Table.new(:candidates)
    anchor = Arel::Table.new(:anchor)
    terms = orderings.each_with_index.map do |order, index|
      [rows["sort_#{index}"], anchor["sort_#{index}"], order]
    end
    endpoint = rows.project(rows[:id]).order(*orders_on(rows, orderings)).take(1)
    neighbor = endpoint.clone.where(after_anchor(terms))
    "COALESCE((#{neighbor.to_sql}), (#{endpoint.to_sql}))"
  end

  def after_anchor(terms)
    terms.reverse_each.reduce(nil) do |tie, (key, reference, order)|
      later = sorts_after(key, reference, order)
      tie ? later.or(key.is_not_distinct_from(reference).and(tie)) : later
    end
  end

  # A comparison with NULL is unknown in SQL. Handle its position explicitly,
  # then let the caller continue to the next key when both values are NULL.
  def sorts_after(key, reference, order)
    later = order.expr.ascending? ? key.gt(reference) : key.lt(reference)
    nulls_after = if order.is_a?(Arel::Nodes::NullsLast)
                    key.eq(nil).and(reference.not_eq(nil))
                  else
                    key.not_eq(nil).and(reference.eq(nil))
                  end
    later.or(nulls_after)
  end
end
