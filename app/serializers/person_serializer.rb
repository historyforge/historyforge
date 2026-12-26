# frozen_string_literal: true

# Represents a Person using the census evidence authorized by the caller.
class PersonSerializer < PersonIndexSerializer
  class ObservationSerializer < CensusRecordSerializer
    def serializable_attributes
      super + [:pob]
    end
  end

  def initialize(person, census_records:, census_households:, url_options:)
    super(person, url_options:)
    @census_records = census_records.sort_by { |record| [record.year, record.id] }
    @census_households = census_households
  end

  def serializable_hash
    {
      id:,
      name:,
      alternate_names:,
      canonical_url:,
      summary:,
      summary_source_links:,
      description:,
      birth_year:,
      death_year:,
      census_observations:,
      source_links:,
      relationships:,
    }
  end

  # @return [Array<String>] Distinct variant given names and surnames.
  def alternate_names
    @alternate_names ||= object.variant_names.map(&:short_name)
  end

  def description
    summary&.squish || CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(object.description).to_s).presence
  end

  def summary
    summary_result&.paragraph
  end

  def summary_source_links
    @summary_source_links ||= Array(summary_result&.sources).map do |record|
      label = record.person_id == object.id ? "#{record.year} census" : "#{record.year}: #{record.name}"
      source_link(record).merge(label:)
    end
  end

  def census_observations
    @census_observations ||= @census_records.map { |record| ObservationSerializer.new(record, formatted: false).serializable_hash }
  end

  def source_links
    @source_links ||= @census_records.map { |record| source_link(record) }
  end

  # @return [Array<Hash>] Person links supported by authorized rows from an unambiguous household.
  def relationships
    @relationships ||= @census_records.flat_map do |record|
      @census_households.fetch(record).members.filter_map do |member|
        next unless member.person_id && member.person_id != object.id

        {
          type: 'census_household_member',
          person_id: member.person_id,
          person_url: routes.person_url(member.person_id, **canonical_url_options),
          source_links: [source_link(record), source_link(member)],
        }
      end
    end
  end

  private

  def summary_result
    return @summary_result if defined?(@summary_result)

    observations = People::CensusSummary::Evidence.call(records: @census_records, households: @census_households)
    @summary_result = People::CensusSummary.call(name: object.name, sex: object.sex, observations:)
  end

  def source_link(record)
    { year: record.year, record_id: record.id, url: routes.polymorphic_url(record, canonical_url_options) }
  end
end
