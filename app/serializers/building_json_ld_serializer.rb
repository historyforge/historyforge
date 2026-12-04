# frozen_string_literal: true

class BuildingJsonLdSerializer < ApplicationSerializer
  MEDIA_TYPES = {
    'photograph' => 'ImageObject',
    'audio' => 'AudioObject',
    'video' => 'VideoObject'
  }.freeze

  def serializable_hash
    {
      '@context' => 'https://schema.org',
      '@type' => 'Place',
      '@id' => "#{object.canonical_url}#building",
      'url' => object.canonical_url,
      'mainEntityOfPage' => object.canonical_url,
      'identifier' => object.id.to_s,
      'name' => object.name,
      'description' => object.description,
      'address' => postal_address,
      'geo' => geo_coordinates,
      'subjectOf' => subject_of.presence
    }.compact
  end

  private

  def postal_address
    address = object.primary_address
    return unless address

    fields = {
      'streetAddress' => address[:street_address],
      'addressLocality' => address[:place],
      'postalCode' => address[:postal_code]
    }.compact
    fields.merge('@type' => 'PostalAddress') if fields.present?
  end

  def geo_coordinates
    coordinates = object.coordinates
    return unless coordinates

    { '@type' => 'GeoCoordinates', 'latitude' => coordinates[:latitude], 'longitude' => coordinates[:longitude] }
  end

  def subject_of
    narratives = object.source_links.map { |source| { '@type' => 'CreativeWork', 'url' => source[:url] } }
    media = object.media_links.map { |source| { '@type' => MEDIA_TYPES.fetch(source[:type]), 'url' => source[:url] } }
    census_documents + narratives + media
  end

  def census_documents
    object.census_observations.map do |observation|
      url = observation.fetch(:source_url)
      {
        '@type' => 'CreativeWork',
        '@id' => "#{url}#census-record",
        'url' => url,
        'name' => "#{observation.fetch(:year)} census record"
      }
    end
  end
end
