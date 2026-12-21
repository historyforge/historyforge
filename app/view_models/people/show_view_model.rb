# frozen_string_literal: true

module People
  # Presents one authorized Person on the HTML detail page, including the evidence
  # the visitor can see and the metadata derived from that same evidence.
  class ShowViewModel
    attr_reader :person, :census_records, :census_households, :navigation

    delegate :name, :canonical_url, :summary, :summary_source_links, to: :representation
    delegate :description, to: :representation, prefix: :meta
    delegate :description, to: :person, prefix: :authored

    # @param person [Person] The record already authorized by the controller.
    # @param census_readable [Proc] Tests both year access and row access for each appearance or peer.
    # @param ability [Ability] The visitor's permissions for associated content and editing.
    # @param url_options [Hash] Request URL options for canonical and source links.
    # @param navigation [Hash, nil] Criteria for previous and next links.
    def initialize(person:, census_readable:, ability:, url_options:, navigation:)
      @person = person
      @ability = ability
      @navigation = navigation

      evidence = LoadCensusEvidence.call(person:, readable: census_readable)
      @census_records = evidence.census_records.sort_by { |record| [record.year, record.id] }
      @census_households = evidence.census_households
      ActiveRecord::Associations::Preloader.new(records: census_records, associations: %i[building locality]).call
      @representation = PersonSerializer.new(person, **evidence.to_h, url_options:)
    end

    # @return [String] Structured metadata. The caller escapes it for the script tag.
    def json_ld
      PersonJsonLdSerializer.new(representation).to_json
    end

    # @return [Array<Array>] Label and display value pairs, in page order.
    def detail_rows
      names = representation.alternate_names
      race = person.race_label
      [
        (['Also recorded as', names.join(', ')] if names.any?),
        (['Born', display_year(person.birth_year, estimated: person.is_birth_year_estimated?)] if person.birth_year),
        (['Died', display_year(person.death_year, estimated: person.is_death_year_estimated?)] if person.death_year),
        (['Place of birth', person.pob] if person.pob.present?),
        (['Race', race] if race),
        (['Sex', Translator.option(:sex, person.sex)] if person.sex.present? && person.sex != 'on'),
        ['Person ID', person.id]
      ].compact
    end

    # @return [Boolean] Whether the page can offer Person editing and matching tools.
    def editable?
      @ability.can?(:update, person)
    end

    # @return [Boolean] Whether to show the alternate census table view.
    def show_census_table?
      editable? || census_records.many? || linked_households.any?
    end

    # @return [Array<Array>] Year and linked household rows, with one appearance per person per year.
    def linked_households
      return @linked_households if @linked_households

      linked = census_households.values.flat_map(&:fellows).select(&:person_id)
      @linked_households = linked.group_by(&:year).sort.map do |year, records|
        ordered = records.sort_by { |record| [record.page_number.to_i, record.page_side.to_s, record.line_number.to_i] }
        [year, ordered.uniq(&:person_id)]
      end
    end

    # @return [Array<Photograph>] Readable photographs in chronological order.
    def photos
      readable_media(person.photos)
    end

    # @return [Array<Audio>] Readable audio recordings in chronological order.
    def audios
      readable_media(person.audios)
    end

    # @return [Array<Video>] Readable videos in chronological order.
    def videos
      readable_media(person.videos)
    end

    # @return [Array<Narrative>] Readable narratives with rich text preloaded.
    def narratives
      person.narratives.accessible_by(@ability).with_all_rich_text.to_a
    end

    # @return [Array<CensusRecord>] Matching candidates available to Person editors.
    def possible_unmatched_records
      return [] unless editable?

      person.possible_unmatched_records || []
    end

    private

    attr_reader :representation

    def display_year(year, estimated:)
      estimated ? "About #{year}" : year.to_s
    end

    def readable_media(scope)
      scope.in_chronological_order.accessible_by(@ability).to_a
    end
  end
end
