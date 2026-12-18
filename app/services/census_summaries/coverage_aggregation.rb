# frozen_string_literal: true

module CensusSummaries
  # Computes a facet histogram and locality coverage from one census table scan.
  class CoverageAggregation
    def initialize(search, locality_ids)
      @search = search
      @locality_ids = locality_ids
    end

    # @param columns [Array<Symbol>] Columns making up the stored facet value.
    # @return [Array<Hash>, nil] Facet counts and coverage pairs, or nil when the
    #   original scope requires a separate aggregation.
    def call(columns)
      return if @locality_ids.empty? || columns.empty? || columns.include?(:locality_id)

      matching = @search.scoped.except(:order, :limit, :offset, :includes)
      return unless compatible?(matching, columns)

      records = matching.klass
      table = records.arel_table
      locality = table[:locality_id]
      facets = columns.map { |column| table[column] }
      count = Arel.star.count
      scope = records.all
      if !matching.where_clause.empty?
        predicate = matching.where_clause.ast
        scope = scope.where(predicate.or(locality.in(@locality_ids)))
        count = count.filter(predicate)
      end

      grouping = Arel::Nodes::NamedFunction.new('GROUPING', [locality])
      sets = Arel::Nodes::GroupingSet.new([locality, Arel::Nodes::Grouping.new(facets)])
      rows = scope.group(sets).pluck(grouping, locality, *facets, count, Arel.star.count, table[:reviewed_at].count)
      partition_counts(rows)
    end

    private

    def compatible?(relation, columns)
      relation.from_clause.empty? && relation.group_values.empty? && relation.having_clause.empty? &&
        !relation.distinct_value && relation.arel.source.right.empty? &&
        columns.all? { |column| relation.klass.column_names.include?(column.to_s) }
    end

    def partition_counts(rows)
      facets = {}
      coverage = {}
      rows.each do |grouping, locality, *values, matching, total, reviewed|
        if grouping.zero?
          coverage[locality] = [total, reviewed] if @locality_ids.include?(locality)
        elsif matching.positive?
          facets[values.size == 1 ? values.first : values] = matching
        end
      end
      [facets, coverage]
    end
  end
end
