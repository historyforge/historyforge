# frozen_string_literal: true

module People
  # Presents one authorized Person on the HTML detail page, including the evidence
  # the visitor can see and the metadata derived from that same evidence.
  class ShowViewModel
    attr_reader :person, :name, :canonical_url, :summary, :summary_source_links, :authored_description,
                :detail_rows, :census_records, :census_households, :photos, :audios, :videos, :narratives,
                :census_card_columns, :photo_columns

    # @param person [Person] The authorized record with link flags from {BuildDetailPage.find_person}.
    # @param evidence [LoadCensusEvidence::Result] The viewer’s authorized census appearances and peers.
    # @param has_census_records [Boolean] Includes links the viewer cannot read, which still prevent deletion.
    # @param ability [Ability] The visitor's permissions for associated content and editing.
    # @param census_readable [Proc] Checks Census schedule and record visibility for a potential match.
    # @param url_options [Hash] Request URL options for canonical and source links.
    def initialize(person:, evidence:, has_census_records:, ability:, census_readable:, url_options:)
      @person = person
      @ability = ability
      @census_readable = census_readable
      @editable = ability.can?(:update, person)
      @deletable = !has_census_records && ability.can?(:destroy, person)

      @census_records = evidence.census_records.sort_by { |record| [record.year, record.id] }
      @census_households = evidence.census_households
      @representation = PersonSerializer.new(
        person, census_records: evidence.census_records, census_households: evidence.census_households, url_options:
      )
      @name = @representation.name
      @canonical_url = @representation.canonical_url
      @summary = @representation.summary
      @summary_source_links = summary ? @representation.summary_source_links : []
      @authored_description = person.description
      @detail_rows = build_detail_rows
      @photos = person.linked_photos ? readable_media(person.photos, ability) : []
      @census_card_columns = grid_columns(census_records.size)
      @photo_columns = grid_columns(photos.size)
      @audios = person.linked_audios ? readable_media(person.audios, ability) : []
      @videos = person.linked_videos ? readable_media(person.videos, ability) : []
      @narratives = person.linked_narratives ? person.narratives.accessible_by(ability).with_all_rich_text.to_a : []
    end

    # @return [String, nil] Plain description for public discovery metadata.
    def meta_description = @representation.description

    # @return [Hash] Structured data for the template to serialize and escape.
    def json_ld
      PersonJsonLdSerializer.new(@representation).serializable_hash
    end

    # @return [Boolean] Whether the page can offer deletion of an unlinked person.
    def deletable? = @deletable

    # @return [Boolean] Whether the page can offer Person editing and matching tools.
    def editable? = @editable

    # @return [Boolean] Whether to show the alternate census table view.
    def show_census_table?
      editable? || census_records.many? || linked_households.any?
    end

    # @return [Array<Array>] Year and linked household rows, with one appearance per person per year.
    def linked_households
      return @linked_households if @linked_households

      linked = census_households.values.flat_map(&:fellows).select(&:person_id)
      @linked_households = linked.group_by(&:year).sort.map do |year, records|
        # Break ties before selecting one appearance per linked person.
        ordered = records.sort_by do |record|
          [record.page_number.to_i, record.page_side.to_s, record.line_number.to_i, record.id]
        end
        [year, ordered.uniq(&:person_id)]
      end
    end

    # @return [Array<CensusRecord>] Readable candidates available to Person editors.
    def possible_unmatched_records
      return [] unless editable?

      candidates = person.possible_unmatched_records || []
      candidates.select(&@census_readable)
    end

    # @param record [CensusRecord] An unmatched candidate already visible on the page.
    # @return [Boolean] Whether the editor can save the Person link on this row.
    def match_census_record?(record)
      editable? && @ability.can?(:update, record)
    end

    private

    # @return [Array<Array>] Label and value pairs in display order. Variable-length name lists follow the short facts.
    def build_detail_rows
      names = @representation.alternate_names
      race = person.race_label
      [
        (['Born', display_year(person.birth_year, estimated: person.is_birth_year_estimated?)] if person.birth_year),
        (['Died', display_year(person.death_year, estimated: person.is_death_year_estimated?)] if person.death_year),
        (['Place of birth', person.pob] if person.pob.present?),
        (['Race', race] if race),
        (['Sex', Translator.option(:sex, person.sex)] if person.sex.present? && person.sex != 'on'),
        ['Person ID', person.id],
        (['Also recorded as', names.join(', ')] if names.any?)
      ].compact
    end

    def display_year(year, estimated:)
      estimated ? "About #{year}" : year.to_s
    end

    # The existing gallery layout uses three columns for evenly filled rows of three.
    def grid_columns(count)
      return 2 if count <= 2
      return 3 if (count % 3).zero?

      4
    end

    def readable_media(scope, ability)
      scope.in_chronological_order.accessible_by(ability).to_a
    end
  end
end
