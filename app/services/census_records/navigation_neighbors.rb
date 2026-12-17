# frozen_string_literal: true

module CensusRecords
  # Finds a row's immediate neighbors in an ordered census search.
  class NavigationNeighbors
    # @param relation [ActiveRecord::Relation] The unpaginated census search, ordered by
    #   individual Arel terms with explicit NULL placement and a primary-key tie breaker.
    def initialize(relation)
      @orders = relation.order_values
      @id = relation.klass.arel_table[:id]
      @candidates = relation.except(:order).reselect(id, *sort_keys)
    end

    # @param record_id [Integer] The census row currently being viewed.
    # @return [Hash, nil] Adjacent IDs, with nil at either edge. If the current row
    #   is outside the search, returns nil.
    def call(record_id)
      candidates.klass.with_connection do |connection|
        connection.select_one(navigation_sql(record_id), 'Census navigation')&.symbolize_keys
      end
    end

    private

    attr_reader :candidates, :orders, :id

    def sort_keys
      orders.each_with_index.map { |order, index| order.expr.expr.as("sort_#{index}") }
    end

    def navigation_sql(record_id)
      anchor = candidates.where(id.eq(record_id))
      <<~SQL
        WITH candidates AS MATERIALIZED (#{candidates.to_sql}), anchor AS (#{anchor.to_sql})
        SELECT (#{neighbor_query(orders.map(&:reverse))}) AS previous_id,
               (#{neighbor_query(orders)}) AS next_id
        FROM anchor
      SQL
    end

    # Both directions stop at one row. They share a scan of just the ID and sort keys.
    def neighbor_query(orderings)
      rows = Arel::Table.new(:candidates)
      anchor = Arel::Table.new(:anchor)
      terms = orderings.each_with_index.map do |order, index|
        [rows["sort_#{index}"], anchor["sort_#{index}"], order]
      end
      ordered = terms.map { |key, _, order| order.class.new(order.expr.class.new(key)) }
      rows.project(rows[:id]).where(after_anchor(terms)).order(*ordered).take(1).to_sql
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
end
