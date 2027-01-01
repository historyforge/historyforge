# frozen_string_literal: true

module GlobalSearch
  # Page an ordered relation containing one row per readable destination.
  # Count before LIMIT so every page reports the same total for unchanged data.
  class ResultWindow
    # @param matches [ActiveRecord::Relation] Unique destinations in display order.
    # @param page [Integer] One-based page validated by Search.
    def initialize(matches, page)
      @matches = matches
      @page = page
    end

    # @return [ActiveRecord::Relation] Page query shared with the benchmark.
    def relation
      @matches.select('*', 'COUNT(*) OVER () AS search_total')
              .limit(Search::PAGE_SIZE).offset((@page - 1) * Search::PAGE_SIZE)
    end

    # @return [Array<ApplicationRecord>] Rows carrying the same window count.
    def rows
      @rows ||= relation.to_a
    end

    # An offset beyond the last match leaves no row to carry the count.
    # Only that case needs a separate count of the unpaginated relation.
    # @return [Integer] Total distinct destinations for this search.
    def total
      return rows.first.search_total if rows.any?

      @page == 1 ? 0 : @matches.count(:all)
    end
  end
end
