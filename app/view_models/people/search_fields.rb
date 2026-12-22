# frozen_string_literal: true

module People
  # Formats a Person search result for the grid and verified CSV output.
  class SearchFields
    CENSUS_COLUMNS = CensusYears::YEARS.map { |year| "census#{year}" }.freeze

    def initialize(person)
      @person = person
    end

    # @param columns [Array<String>] Supported export columns in header order.
    # @return [Array] Values in the same order, including blank cells.
    def self.values(person, columns)
      fields = new(person)
      columns.map { |column| fields.value(column) }
    end

    def name
      RecordDisplayName.call(
        last_name: @person.last_name, first_name: @person.first_name, middle_name: @person.middle_name,
        name_prefix: @person.name_prefix, name_suffix: @person.name_suffix
      )
    end

    # @return [String, nil] The matching variant on a joined search row, when different from the primary name.
    def matched_name
      return unless @person.has_attribute?(:matched_last_name) && @person.matched_last_name.present?
      return if @person.first_name == @person.matched_first_name && @person.last_name == @person.matched_last_name

      RecordDisplayName.call(first_name: @person.matched_first_name, last_name: @person.matched_last_name)
    end

    # @param column [String] A supported People search column.
    # @return [Object, nil] The value before adding grid-specific links and labels.
    def value(column)
      case column
      when 'name'
        name
      when 'locality_ids'
        @person.localities.map(&:short_name)
      when 'id', 'sex', 'race', 'birth_year', 'death_year', 'pob', 'description'
        @person.public_send(column)
      when *CENSUS_COLUMNS
        @person[column]
      end
    end
  end
end
