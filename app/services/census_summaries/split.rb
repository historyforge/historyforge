# frozen_string_literal: true

module CensusSummaries
  class Split
    CATEGORIES_PER_PAGE = 12

    attr_reader :statistics, :groups, :excluded, :primary_totals, :page

    # Counts the authorized search records once. Only records classified as usable for
    # both fields contribute to primary totals and within-category percentages.
    # @yieldparam columns [Array<Symbol>] The stored columns for both facets.
    # @yieldreturn [Hash, nil] Precomputed counts, or nil to count the search normally.
    def initialize(search, field, split_field, page:)
      primary = CensusFacet.new(search, field)
      secondary = CensusFacet.new(search, split_field)
      primary_columns = primary.columns
      secondary_columns = secondary.columns
      primary_counts = Hash.new(0)
      secondary_counts = Hash.new(0)
      combinations = Hash.new { |hash, key| hash[key] = Hash.new(0) }
      @excluded = Hash.new(0)

      # Facets can share a stored column, such as age and birth month in 1950.
      columns = primary_columns | secondary_columns
      primary_indexes = primary_columns.map { |column| columns.index(column) }
      secondary_indexes = secondary_columns.map { |column| columns.index(column) }
      counts = yield columns if block_given?
      counts ||= search.scoped.except(:order, :limit, :offset, :includes).group(*columns).count
      counts.each do |values, count|
        primary_values = values.values_at(*primary_indexes)
        secondary_values = values.values_at(*secondary_indexes)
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
      @primary_totals = @statistics.fetch(:rows).select { |_, count| count.positive? }.to_h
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
      primary_totals.size.fdiv(CATEGORIES_PER_PAGE).ceil
    end

    # @param categories [Array<Array>] Primary label-and-total pairs in display order.
    # @return [Array<Array>] Pairs for the current chart page.
    def visible_categories(categories)
      categories.slice(first_index, CATEGORIES_PER_PAGE)
    end

    def first_index
      (page - 1) * CATEGORIES_PER_PAGE
    end

    # @return [Float] Percentage of usable records with this primary label, before rounding.
    def percentage(label, count)
      count.fdiv(primary_totals.fetch(label)) * 100
    end

    # @param categories [Array<Array>] Primary label-and-total pairs for the current page.
    # @param percentages [Boolean] Express values as shares of each primary category.
    # @return [Hash] Chart labels and datasets for the split values with data on this page.
    def chart_data(categories, percentages:)
      datasets = groups.each_with_index.filter_map do |group, index|
        counts = group.fetch(:counts)
        data = categories.map do |label, _|
          count = counts.fetch(label, 0)
          percentages ? percentage(label, count) : count
        end
        { label: group.fetch(:label).to_s, index:, data: } if data.any?(&:positive?)
      end
      { labels: categories.map { |label, _| label.to_s }, datasets: }
    end
  end
end
