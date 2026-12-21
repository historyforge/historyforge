# frozen_string_literal: true

module CensusRecords
  # Builds the public identity and provenance of a single census transcription.
  class PublicRecord
    delegate :id, to: :@record
    attr_reader :definition

    # @param record [CensusRecord] A row authorized by the caller.
    # @param url_options [Hash] Request origin and any mount prefix.
    def initialize(record, url_options:)
      @record = record
      @definition = record.census_definition
      @url_options = url_options.merge(People::PublicUrlOptions.call)
      @routes = Rails.application.routes.url_helpers
    end

    def name
      @record.name.presence
    end

    def title
      [name || 'Census record', definition.name].join(' — ')
    end

    def census
      { id: definition.id, jurisdiction: definition.jurisdiction, year: definition.year,
        name: definition.name, reference_date: definition.reference_date.iso8601 }
    end

    def canonical_url
      @canonical_url ||= @routes.census_record_url(**@url_options, **definition.route_options, id:)
    end

    def detail_url
      @routes.api_v1_census_record_url(**@url_options, **definition.route_options, id:)
    end

    def fields
      @fields ||= PublicFields.new(@record)
    end

    # @return [Hash, nil] HistoryForge locality, which may use a modern name.
    def locality
      locality = @record.locality
      { id: locality.id, name: locality.short_name } if locality
    end

    def source
      { geography:, locator:, citation:, guide_url: definition.source_guide_url }.compact
    end

    def geography
      @geography ||= fields.source_values(PublicFields::LOCATION)
    end

    def locator
      @locator ||= fields.source_values(PublicFields::LOCATOR)
    end

    def citation
      subdivisions = geography.except(:post_office).values.reverse
      labels = geography.slice(:post_office).merge(locator).map { |field, value| "#{fields.label(field)} #{value}" }
      [definition.name, *subdivisions, *labels].join(', ')
    end

    def summary
      @summary ||= HistoricalSummary.new(
        name:, census_name: definition.name, place: geography.except(:post_office).values.reverse.join(', '),
        locality: (locality&.fetch(:name) if geography[:city].blank?), fields:,
      ).call
    end

    # @return [Hash] Website attribution and any declared transcription license.
    def attribution
      { name: ENV['APP_NAME'].presence || 'HistoryForge', url: @routes.root_url(**@url_options), license_url: }.compact
    end

    # @return [Hash] Subsequent research context, including public canonical entity references.
    def research
      { locality:, address: @record.try(:street_address).presence, associations: }.compact
    end

    # @return [Hash] Public Person and Building links established by HistoryForge.
    def associations
      @associations ||= PublicAccess.new(definition).linked_entities(@record).to_h do |type, entity_id|
        url = @routes.public_send(:"#{type}_url", entity_id, **@url_options)
        [type, { id: entity_id, url:, identifier: "#{url}##{type}" }]
      end
    end

    private

    def license_url
      uri = URI.parse(ENV.fetch('CENSUS_DATA_LICENSE_URL', ''))
      uri.to_s if uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?
    rescue URI::InvalidURIError
      nil
    end
  end
end
