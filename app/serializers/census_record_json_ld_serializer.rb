# frozen_string_literal: true

# Represents the transcription as a source document, linked to public
# HistoryForge entity identifiers where those associations exist.
class CensusRecordJsonLdSerializer < ApplicationSerializer
  OBSERVATIONS = %i[age age_months pob relation_to_head occupation industry worker_class
                    employment unemployed_months unemployed_weeks_1909 activity_last_week
                    year_immigrated year_naturalized naturalized_alien years_married
                    owned_or_rented residence_1935_town].freeze

  def serializable_hash
    {
      '@context' => 'https://schema.org',
      '@type' => 'CreativeWork',
      '@id' => "#{object.canonical_url}#census-record",
      'url' => object.canonical_url,
      'mainEntityOfPage' => object.canonical_url,
      'identifier' => "#{object.definition.id}:#{object.id}",
      'name' => object.title,
      'description' => object.summary,
      'temporalCoverage' => object.census.fetch(:reference_date),
      'spatialCoverage' => geography,
      'citation' => citation,
      'hasPart' => observations,
      'about' => reference(:person),
      'mentions' => reference(:building),
      'publisher' => publisher,
      'license' => object.attribution[:license_url],
      'encoding' => { '@type' => 'MediaObject', 'encodingFormat' => 'application/json', 'contentUrl' => object.detail_url }
    }.compact
  end

  private

  def publisher
    attribution = object.attribution
    { '@type' => 'Organization', 'name' => attribution.fetch(:name), 'url' => attribution.fetch(:url) }
  end

  def geography
    location = object.geography.except(:post_office).values.reverse.join(', ').presence
    return unless location

    { '@type' => 'Place', 'name' => location }
  end

  def citation
    guide = object.definition.source_guide_url
    {
      '@type' => 'CreativeWork',
      'name' => object.definition.name,
      'identifier' => [
        property('census_definition', 'Census definition', object.definition.id),
        property('jurisdiction', 'Jurisdiction', object.definition.jurisdiction),
        property('year', 'Census year', object.definition.year),
        *object.locator.map { |field, value| property(field, object.fields.label(field), value) }
      ],
      'description' => object.citation,
      'temporalCoverage' => object.census.fetch(:reference_date),
      'subjectOf' => ({ '@type' => 'CreativeWork', 'name' => 'Census research guide', 'url' => guide } if guide)
    }.compact
  end

  def observations
    entries = OBSERVATIONS.filter_map do |field|
      value = object.fields.value(field)
      property(field, object.fields.label(field), value) if value.present?
    end
    return if entries.empty?

    { '@type' => 'Dataset', 'name' => 'Transcribed census fields', 'variableMeasured' => entries }
  end

  def property(field, label, value)
    { '@type' => 'PropertyValue', 'propertyID' => field.to_s, 'name' => label, 'value' => value }
  end

  def reference(type)
    entity = object.associations[type]
    { '@id' => entity.fetch(:identifier) } if entity
  end
end
