# frozen_string_literal: true

module People
  # The People grid and index_people_on_name_order must use identical keys.
  class NameOrder
    PARTS = %w[last_name first_name middle_name].freeze
    DIRECTIONS = { previous_id: ['<', 'DESC'], next_id: ['>', 'ASC'] }.freeze

    # Missing name parts sort with empty strings, so every key is comparable.
    # @return [Arel::Nodes::NamedFunction] The grid's case-insensitive sort expression.
    def self.expression(table, part)
      name = Arel::Nodes::NamedFunction.new('COALESCE', [table[part], Arel::Nodes.build_quoted('')])
      Arel::Nodes::NamedFunction.new('LOWER', [name])
    end

    # Seek from the current row and wrap at the boundary in one database snapshot.
    # The final ID distinguishes people with identical normalized names.
    # @param neighbor_key [:previous_id, :next_id] Direction in alphabetical order.
    # @return [Integer, nil] The neighbor's ID, or nil if the anchor was deleted.
    def self.neighbor_id(record_id, neighbor_key)
      comparison, direction = DIRECTIONS.fetch(neighbor_key)
      keys = sort_keys(Person.arel_table)
      anchor = Person.where(id: record_id).select(:id, *PARTS)
      references = sort_keys(Arel::Table.new(:anchor))
      order = keys.map { |key| "#{key} #{direction}" }.join(', ')
      sql = <<~SQL
        SELECT COALESCE(
          (SELECT id FROM people
           WHERE ROW(#{keys.join(', ')}) #{comparison} ROW(#{references.join(', ')})
           ORDER BY #{order} LIMIT 1),
          (SELECT id FROM people ORDER BY #{order} LIMIT 1)
        )
        FROM (#{anchor.to_sql}) AS anchor
      SQL
      Person.with_connection { |connection| connection.select_value(sql, 'Search navigation') }
    end

    def self.sort_keys(table)
      PARTS.map { |part| expression(table, part).to_sql } + ["#{table.name}.id"]
    end
    private_class_method :sort_keys
  end
end
