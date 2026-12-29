# frozen_string_literal: true

# Represents a building using the evidence authorized by the caller.
class PublicBuildingSerializer < BuildingIndexSerializer
  def initialize(building, evidence:, url_options:)
    super(building, url_options:)
    @evidence = evidence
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

  def historical_addresses
    historical = addresses - [primary_address_record]
    historical.sort_by { |address| [-(address.year || 0), address.id] }.map { |address| serialize_address(address) }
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

  # @return [Array<Hash>] Year and canonical source URL for each JSON-LD
  #   citation, without resolving recorded addresses or linked people.
  def census_citations
    ordered_observations.map do |observation|
      { year: observation.year, source_url: census_url(observation) }
    end
  end

  # @return [Array<Hash>] Full public API observations in citation order.
  def census_observations
    ordered_observations.map do |observation|
      {
        year: observation.year,
        record_id: observation.record_id,
        source_url: census_url(observation),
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

  def ordered_observations
    @evidence.census_observations
             .uniq { |observation| [observation.year, observation.record_id] }
             .sort_by { |observation| [observation.year, observation.record_id] }
  end

  def census_url(observation)
    routes.polymorphic_url(observation.record, canonical_url_options)
  end

  def summary_result
    @summary_result ||= Buildings::Summary.call(building: object, evidence: @evidence)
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
    return unless person_id && @evidence.readable_person_ids.include?(person_id)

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
