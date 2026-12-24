# frozen_string_literal: true

# Resolves a Census schedule from the path, independently of access and search rules.
module HasCensusDefinition
  extend ActiveSupport::Concern

  included do
    helper_method :census_definition, :census_route_options, :year, :resource_class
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
end
