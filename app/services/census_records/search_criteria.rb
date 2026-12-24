# frozen_string_literal: true

module CensusRecords
  # Defines the parameters shared by Census list, grid and navigation requests.
  module SearchCriteria
    NAVIGATION_FILTERS = %i[summary_rows facet split_by chart_mode order locality_slug].freeze
    GRID_PARAMETERS = [:facet, :split_by, :chart_mode, :order, :locality_slug, { summary_rows: {} }].freeze
    SEARCH_QUERY_KEYS = (%i[s scope from to f g sort results] + NAVIGATION_FILTERS).map(&:to_s).freeze

    # @param query [Hash] The incoming query parameters on a Census landing page.
    # @return [Boolean] Whether a landing request belongs on the search URL.
    def self.filtered_landing?(query)
      !query['reset'] && (query.keys & SEARCH_QUERY_KEYS).any?
    end
  end
end
