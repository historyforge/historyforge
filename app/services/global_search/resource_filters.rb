# frozen_string_literal: true

module GlobalSearch
  # Compile only the public fields supported for this destination. Explicit
  # name and street constraints are tested on individual evidence rows.
  class ResourceFilters
    FIELDS = {
      'person' => %i[name first_name last_name sex pob birth_year death_year],
      'building' => %i[address name street_name year_earliest year_latest as_of_year stories building_types_id],
      'photograph' => %i[caption description photograph_year]
    }.freeze
    LABELS = CensusFilters::LABELS.merge(
      death_year: 'Death year', name: 'Building name', year_earliest: 'Built', year_latest: 'Demolished',
      as_of_year: 'As of year', stories: 'Stories', building_types_id: 'Building type',
      caption: 'Caption', description: 'Description'
    ).freeze
    TITLES = { 'person' => 'People', 'building' => 'Buildings', 'photograph' => 'Photographs' }.freeze

    attr_reader :type, :reading, :filters

    def initialize(type, reading)
      @type = type
      @reading = reading
      @filters = {}
    end

    def title = TITLES.fetch(type)
    def link_label = title

    # @return [ResourceFilters, nil] Reject unsupported combinations as a unit.
    def compile
      return unless reading.clauses.all? { |clause| FIELDS.fetch(type).include?(clause.field) && add(clause) }

      self
    end

    def label
      parts = reading.clauses.map { |clause| describe(clause) }
      parts << "Keywords “#{reading.keywords}”" if reading.keywords.present?
      parts.join(' · ')
    end

    # The People grid searches associated names only. Global search also
    # checks the preferred name, which can differ from every recorded row.
    def grid?
      return false if type == 'photograph' || reading.keywords.present? || address

      filters.keys.intersection(ResourceMatches::NAMES).empty?
    end

    # @return [String, nil] Address text requiring the index's abbreviation rules.
    def address
      reading.clauses.find { |clause| clause.field == :address }&.value
    end

    # @return [ActiveRecord::Relation] One matching source per public destination.
    def documents(ranking)
      ResourceMatches.new(self, ranking).documents
    end

    private

    def personal_name?(field)
      field == :name && type == 'person'
    end

    def add(clause)
      field, operator, value = clause.deconstruct
      return true if %i[photograph_year address].include?(field)
      return false unless valid_sex?(field, value)
      return false if value.is_a?(Integer) && !year_allowed?(field, operator, value)

      field = :first_name_or_last_name if personal_name?(field)
      filters["#{field}_#{operator}"] = operator == :in ? [value] : value.to_s
    end

    def valid_sex?(field, value)
      field != :sex || Person.sex_choices.include?(value)
    end

    def year_allowed?(field, operator, value)
      range = type == 'building' ? BuildingHistory::YEAR_RANGE : (1000..Date.current.year)
      return false unless range.cover?(value)

      filters["#{field}_gteq"] = range.min.to_s if operator == :lt
      filters["#{field}_lteq"] = range.max.to_s if operator == :gt
      true
    end

    def describe(clause)
      field, operator, value = clause.deconstruct
      return "Address matches “#{value}”" if field == :address
      return "First or last name contains #{value}" if personal_name?(field)

      predicate = CensusFilters::OPERATORS.fetch(operator)
      return "Dated in #{value} (including estimates)" if field == :photograph_year && operator == :eq
      return "Date #{predicate} #{value} (including estimates)" if field == :photograph_year

      value = BuildingType.find(value).name if field == :building_types_id
      "#{LABELS.fetch(field)} #{predicate} #{value}"
    end
  end
end
