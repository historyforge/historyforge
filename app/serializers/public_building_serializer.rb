# frozen_string_literal: true

# Represents a building using the evidence authorized by the caller.
class PublicBuildingSerializer < ApplicationSerializer
  def initialize(building, evidence:, url_options:, people_visible:)
    super(building)
    @evidence = evidence
    @url_options = url_options
    @people_visible = people_visible
  end

  def serializable_hash
    {
      id:,
      name:,
      canonical_url:,
      summary:,
      summary_source_links:,
      description:,
      primary_address:,
      historical_addresses:,
      locality:,
      building_types:,
      construction:,
      coordinates:,
      predecessors:,
      successors:,
      census_observations:,
      source_links:,
      media_links:,
    }
  end

  delegate :id, to: :object

  def name
    object.name.presence || primary_address&.fetch(:street_address) || "Building #{id}"
  end

  def canonical_url
    @canonical_url ||= routes.building_url(object, **canonical_url_options)
  end

  def summary
    summary_result.paragraph
  end

  def summary_source_links(local: false)
    return summary_result.source_links if local

    @summary_source_links ||= summary_result.source_links.map do |source|
      source.merge(url: "#{canonical_url}#{source.fetch(:url)}")
    end
  end

  def description
    summary&.squish.presence || object.description&.to_plain_text&.squish.presence
  end

  def primary_address
    serialize_address(primary_address_record) if primary_address_record
  end

  def historical_addresses
    historical = addresses - [primary_address_record]
    historical.sort_by { |address| [-(address.year || 0), address.id] }.map { |address| serialize_address(address) }
  end

  def locality
    place = object.locality
    { id: place.id, name: place.name } if place
  end

  def building_types
    object.building_types.map { |type| { id: type.id, name: type.name } }
  end

  def construction
    demolished = true if object.year_latest? || object.year_latest_circa?

    {
      stories: object.stories,
      frame: object.frame_type_name,
      lining: object.lining_type_name,
      architects: object.architects.map(&:name).sort,
      built_year: object.year_earliest,
      built_circa: object.year_earliest_circa,
      demolished_year: object.year_latest,
      demolished_circa: object.year_latest_circa,
      demolished:,
    }
  end

  def coordinates
    latitude = object.latitude
    longitude = object.longitude
    { latitude: latitude.to_f, longitude: longitude.to_f } if latitude && longitude
  end

  def predecessors
    history_links(@evidence.incoming_history, :predecessor_id)
  end

  def successors
    history_links(@evidence.outgoing_history, :successor_id)
  end

  def census_observations
    @evidence.census_observations
             .uniq { |observation| [observation.year, observation.record_id] }
             .sort_by { |observation| [observation.year, observation.record_id] }
             .map do |observation|
      {
        year: observation.year,
        record_id: observation.record_id,
        source_url: routes.polymorphic_url(observation.record, canonical_url_options),
        origin_building_id: observation.origin_building_id,
        recorded_address: observation.recorded_address,
        person_url: person_url(observation.record.person_id),
      }
    end
  end

  def source_links
    narratives = @evidence.narratives.sort_by { |record| [record.weight || Float::INFINITY, record.id] }
    associated_links(narratives)
  end

  def media_links
    [@evidence.photos, @evidence.audios, @evidence.videos].flat_map do |records|
      media = records.sort_by { |record| [record.date_start.nil? ? 1 : 0, record.date_start, record.id] }
      associated_links(media)
    end
  end

  private

  def routes
    Rails.application.routes.url_helpers
  end

  def canonical_url_options
    @canonical_url_options ||= @url_options.merge(People::PublicUrlOptions.call)
  end

  def summary_result
    @summary_result ||= Buildings::Summary.call(building: object, evidence: @evidence)
  end

  def addresses
    @addresses ||= object.addresses.sort_by(&:id)
  end

  def primary_address_record
    return @primary_address_record if defined?(@primary_address_record)

    @primary_address_record = addresses.find(&:is_primary?) || addresses.first
  end

  def serialize_address(address)
    {
      street_address: address.address(place: nil).squish.presence,
      place: address.city.presence,
      postal_code: address.postal_code.presence,
      as_of_year: address.year,
    }
  end

  def history_links(transitions, related_id)
    transitions.map do |transition|
      building_id = transition.public_send(related_id)
      {
        building_id:,
        canonical_url: routes.building_url(building_id, **canonical_url_options),
        transition_type: transition.transition_type,
        effective_year: transition.effective_year,
      }
    end.sort_by { |link| [link[:effective_year] || Float::INFINITY, link[:building_id]] }
  end

  def person_url(person_id)
    return unless @people_visible && person_id && @evidence.people_by_id.key?(person_id)

    routes.person_url(person_id, **canonical_url_options)
  end

  def associated_links(records)
    records.map do |record|
      {
        type: record.model_name.singular,
        id: record.id,
        url: routes.polymorphic_url([object, record], canonical_url_options),
      }
    end
  end
end
