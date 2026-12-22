# frozen_string_literal: true

module CensusRecords
  # Presents the full Census HTML document from a readable record and its authorized evidence.
  class ShowViewModel
    # Explicit grid criteria for breadcrumbs and edit links, and the current search for previous and next.
    Navigation = Data.define(:criteria, :search)

    attr_reader :record, :fields, :source, :navigation, :title, :browser_title, :canonical_url, :reference_date,
                :place, :fellows, :match_suggestions, :linked_person, :linked_building

    # @param record [CensusRecord] The record already authorized by the controller.
    # @param source [PublicRecord] The summary, citation, and canonical identity of that record.
    # @param evidence [LoadDetailEvidence::Result] Readable household and optional matching evidence.
    # @param navigation [Navigation, nil] Private navigation context, absent for public documents.
    # @param ability [Ability] Determines which linked records the visitor may read.
    # @param people_visible [Boolean] Whether this request can link to People records.
    # @param public_document [Boolean] Whether this is the anonymous full document.
    # @param publish_metadata [Boolean] Whether this response may include discovery metadata.
    def initialize(record:, source:, evidence:, navigation:, ability:, people_visible:, public_document:, publish_metadata:)
      @record = record
      @fields = DisplayFields.new(record)
      @source = source
      @navigation = navigation
      @public_document = public_document
      @publish_metadata = publish_metadata

      @title = fields.name.presence || 'Census record'
      @browser_title = source.title
      @canonical_url = source.canonical_url
      @reference_date = source.definition.reference_date
      @place = ["#{record.county} County", record.city, ("Ward #{record.ward}" if record.ward)].compact.join(', ')
      @fellows = evidence.fellows.map { |fellow| DisplayFields.new(fellow) }
      @match_suggestions = evidence.match_suggestions

      person = record.person if people_visible && record.person_id
      @linked_person = person if person && ability.can?(:read, person)
      building = record.building
      @linked_building = building if building && ability.can?(:read, building)
    end

    def public_document? = @public_document

    def publish_metadata? = @publish_metadata

    def suggest_matches? = !match_suggestions.nil?

    # @return [Boolean] Whether to show the transcription's address alongside or instead of the building link.
    def show_census_address?
      linked_building.nil? || linked_building.street_address.include?("\n")
    end

    # @return [Hash] Structured data for the HTML template to serialize and escape.
    def json_ld
      CensusRecordJsonLdSerializer.new(source).serializable_hash
    end
  end
end
