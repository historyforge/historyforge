# frozen_string_literal: true

module CensusRecords
  # Seeks in the default Census grid order using index_census_YEAR_records_on_page_order.
  class PageNeighbor
    DIRECTIONS = { previous_id: ['<', 'DESC'], next_id: ['>', 'ASC'] }.freeze

    # @param readable [ActiveRecord::Relation] The schedule scoped to the viewer's read permissions.
    # @param expressions [Array] Grid page keys in ascending order, before the final ID.
    def initialize(readable, expressions)
      @readable = readable
      @expressions = expressions
    end

    # Seek and wrap within one snapshot. Each subquery has the same visibility
    # scope, including the anchor in case its review status has changed.
    # @param neighbor_key [:previous_id, :next_id] Direction in grid order.
    # @return [Integer, nil] Neighbor ID, or nil for a missing or unreadable anchor.
    def call(record_id, neighbor_key)
      comparison, direction = DIRECTIONS.fetch(neighbor_key)
      projection = @expressions.each_with_index.map { |expression, i| expression.as("part_#{i}") }
      rows = @readable.reselect(:id, *projection)
      keys = sort_keys('candidate')
      order = keys.map { |key| "#{key} #{direction}" }.join(', ')
      sql = <<~SQL
        SELECT COALESCE(
          (SELECT id FROM (#{rows.to_sql}) AS candidate
           WHERE ROW(#{keys.join(', ')}) #{comparison} ROW(#{sort_keys('anchor').join(', ')})
           ORDER BY #{order} LIMIT 1),
          (SELECT id FROM (#{rows.to_sql}) AS candidate ORDER BY #{order} LIMIT 1)
        )
        FROM (#{rows.where(id: record_id).to_sql}) AS anchor
      SQL
      @readable.klass.with_connection { |connection| connection.select_value(sql, 'Search navigation') }
    end

    private

    # A NULL would make a row comparison indeterminate. Sort a missing value
    # after all real values, including zero and the empty string. The original
    # district is NOT NULL, but its extracted numeric part can be missing.
    def sort_keys(source)
      table = @readable.klass.arel_table
      @expressions.each_with_index.flat_map do |expression, i|
        key = "#{source}.part_#{i}"
        next key if expression == table[:enum_dist]

        substitute = expression == table[:page_side] ? "''" : '0'
        ["(#{key} IS NULL)", "COALESCE(#{key}, #{substitute})"]
      end + ["#{source}.id"]
    end
  end
end
