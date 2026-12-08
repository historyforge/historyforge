# frozen_string_literal: true

module CensusSummaries
  class Split
    GROUPS_PER_PAGE = 6

    attr_reader :statistics, :groups, :excluded, :page

    def initialize(search, field, split_field, page:)
      primary = CensusFacet.new(search, field)
      secondary = CensusFacet.new(search, split_field)
      primary_columns = primary.columns
      secondary_columns = secondary.columns
      primary_counts = Hash.new(0)
      secondary_counts = Hash.new(0)
      combinations = Hash.new { |hash, key| hash[key] = Hash.new(0) }
      @excluded = Hash.new(0)

      search.scoped.except(:order, :limit, :offset, :includes)
            .group(*primary_columns, *secondary_columns).count.each do |values, count|
        primary_values = values.first(primary_columns.size)
        secondary_values = values.drop(primary_columns.size)
        primary_value = primary_columns.one? ? primary_values.first : primary_values
        secondary_value = secondary_columns.one? ? secondary_values.first : secondary_values
        status, group_label = secondary.classify_stored_value(secondary_value)
        if status == 'value'
          secondary_counts[secondary_value] += count
          primary_counts[primary_value] += count
          combinations[group_label][primary_value] += count
        else
          @excluded[status] += count
        end
      end

      @statistics = primary.calculate(primary_counts)
      @statistics[:matching] += excluded.values.sum
      secondary_statistics = secondary.calculate(secondary_counts)
      @conditional = secondary_statistics.fetch(:conditional)
      @groups = secondary_statistics.fetch(:rows).filter_map do |label, count|
        next if count.zero?

        group = primary.calculate(combinations.fetch(label))
        group.merge(label:, counts: group.fetch(:rows).to_h)
      end
      @page = page.to_i.clamp(1, [page_count, 1].max)
    end

    def conditional?
      @conditional
    end

    def page_count
      groups.size.fdiv(GROUPS_PER_PAGE).ceil
    end

    def visible_groups
      groups.slice(first_index, GROUPS_PER_PAGE)
    end

    def first_index
      (page - 1) * GROUPS_PER_PAGE
    end

    def rows
      rows_by_value = Hash.new { |hash, label| hash[label] = [] }
      groups.each do |group|
        group.fetch(:rows).each do |label, count|
          rows_by_value[label] << [label, count, group] if count.positive?
        end
      end
      statistics.fetch(:rows).flat_map { |label, _count| rows_by_value[label] }
    end
  end
end
