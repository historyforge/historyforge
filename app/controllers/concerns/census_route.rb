# frozen_string_literal: true

# Resolves URL identity from Rails path captures before visibility and record lookup.
module CensusRoute
  extend ActiveSupport::Concern

  NAVIGATION_FILTERS = %i[summary_rows facet split_by chart_mode order locality_slug].freeze
  SEARCH_QUERY_KEYS = (%i[s scope from to f g sort results] + NAVIGATION_FILTERS).map(&:to_s).freeze

  # @param query [Hash] The incoming query parameters on a census landing page.
  # @return [Boolean] Whether the request belongs on the filtered search URL.
  def self.filtered_landing?(query)
    !query['reset'] && (query.keys & SEARCH_QUERY_KEYS).any?
  end

  included do
    helper_method :census_definition, :census_route_options, :year, :resource_class, :navigation_hint_cookie
  end

  # @return [CensusDefinition] The exact schedule selected by the URL.
  # @raise [ActiveRecord::RecordNotFound] For an unknown jurisdiction or year.
  def census_definition
    @census_definition ||= begin
      jurisdiction, year = request.path_parameters.values_at(:jurisdiction, :year)
      CensusRegistry.for_jurisdiction(jurisdiction, year) || raise(ActiveRecord::RecordNotFound, 'Unknown census')
    end
  end

  # @return [Integer] The census year used by existing federal settings and storage.
  def year
    census_definition.year
  end

  private

  def census_route_options
    census_definition.route_options
  end

  # @return [Class<CensusRecord>] Model backing the schedule selected by the URL.
  def resource_class
    census_definition.model
  end

  # @return [String] The session search key for this census grid.
  def search_key
    census_definition.year_in_words || census_definition.id
  end

  # @return [String] A browser-readable cookie name shared by the search and its record pages.
  def navigation_hint_cookie
    "hf_census_navigation_#{year}"
  end
end
