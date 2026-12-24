# frozen_string_literal: true

module CensusRecords
  # Defines the parameters shared by Census list, grid and navigation requests.
  module SearchCriteria
    BULK_LIMIT = 100

    NAVIGATION_FILTERS = %i[summary_rows facet split_by chart_mode order].freeze
    GRID_PARAMETERS = [:facet, :split_by, :chart_mode, :order, { summary_rows: {} }].freeze
  end
end
