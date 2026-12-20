# frozen_string_literal: true

# Resolves URL identity from Rails path captures before visibility and record lookup.
module CensusRoute
  extend ActiveSupport::Concern

  included do
    helper_method :census_definition, :census_route_options, :year
  end

  # @return [CensusDefinition] The exact schedule selected by the URL.
  # @raise [ActiveRecord::RecordNotFound] For an unknown jurisdiction or year.
  def census_definition
    @census_definition ||= begin
      path = request.path_parameters
      definition = if legacy_census_url?
                     CensusRegistry.legacy_federal(path[:year])
                   else
                     CensusRegistry.for_jurisdiction(path[:jurisdiction], path[:year])
                   end
      definition || raise(ActiveRecord::RecordNotFound, 'Unknown census')
    end
  end

  # @return [Integer] The census year used by existing federal settings and storage.
  def year
    census_definition.year
  end

  private

  def census_route_options
    { jurisdiction: census_definition.jurisdiction, year: }
  end

  def legacy_census_url?
    request.path_parameters[:legacy_census_url] == true
  end

  # Preserve encoding and repeated query keys on old saved links.
  def redirect_census_url(path)
    location = [path, request.query_string.presence].compact.join('?')
    redirect_to location, allow_other_host: false, status: :moved_permanently
  end
end
