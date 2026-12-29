# frozen_string_literal: true

module CensusRecords
  # Presents the full Census HTML document from a readable record and its authorized evidence.
  class ShowViewModel
    attr_reader :record, :fields, :source, :title, :browser_title, :canonical_url, :reference_date,
                :place, :linked_person, :linked_building

    # @param record [CensusRecord] The record already authorized by the controller.
    # @param source [PublicRecord] The summary, citation, and canonical identity of that record.
    # @param suggest_matches [Boolean] Whether the viewer may see matching evidence.
    # @yieldreturn [LoadDetailEvidence::Result] Authorized evidence, loaded only if rendered.
    # @param ability [Ability] Determines which linked records the visitor may read.
    # @param publish_metadata [Boolean] Whether this response may include discovery metadata.
    def initialize(record:, source:, ability:, publish_metadata:, suggest_matches:, &load_evidence)
      @record = record
      @fields = DisplayFields.new(record)
      @source = source
      @publish_metadata = publish_metadata

      @title = fields.name.presence || 'Census record'
      @browser_title = source.title
      @canonical_url = source.canonical_url
      @reference_date = source.definition.reference_date
      @place = ["#{record.county} County", record.city, ("Ward #{record.ward}" if record.ward)].compact.join(', ')
      @load_evidence = load_evidence
      @suggest_matches = suggest_matches

      person = record.person if record.person_id
      @linked_person = person if person && ability.can?(:read, person)
      building = record.building
      @linked_building = building if building && ability.can?(:read, building)
    end

    def publish_metadata? = @publish_metadata

    def suggest_matches? = @suggest_matches

    def match_suggestions = evidence.match_suggestions

    # @return [Array<DisplayFields>] Readable peers in Census order.
    def fellows
      @fellows ||= evidence.fellows.map { |fellow| DisplayFields.new(fellow) }
    end

    # @return [Boolean] Whether to show the transcription's address alongside or instead of the building link.
    def show_census_address?
      linked_building.nil? || linked_building.street_address.include?("\n")
    end

    # @return [Hash] Structured data for the HTML template to serialize and escape.
    def json_ld
      CensusRecordJsonLdSerializer.new(source).serializable_hash
    end

    private

    def evidence
      @evidence ||= @load_evidence.call
    end
  end
end
