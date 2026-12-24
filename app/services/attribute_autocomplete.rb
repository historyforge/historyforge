# frozen_string_literal: true

# When filling in the census form, the text fields that accept a proper string - such as names and relation to head -
# have an autocomplete feature that offers choices based on what has been entered that year for that attribute.
class AttributeAutocomplete
  STREET_COLUMNS = { 'street_name' => :name, 'street_house_number' => :house_number }.freeze
  NAME_COLUMNS = { 'first_name' => :first_name, 'middle_name' => :middle_name, 'last_name' => :last_name }.freeze

  # @param ability [Ability] The viewer's census read and transcription permissions.
  def initialize(attribute:, term:, year:, ability:,
                 resource_class: CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year)&.model)
    @attribute = attribute
    @term = term
    @year = year
    @resource_class = resource_class
    @ability = ability
  end

  attr_reader :attribute, :term, :year, :resource_class

  # @return [Array<String>] Distinct suggestions, or none for an unsupported field.
  def perform
    return [] unless attribute.is_a?(String)

    results = if STREET_COLUMNS.key?(attribute)
                suggestions(transcription_addresses, STREET_COLUMNS.fetch(attribute))
              elsif attribute == 'street_address'
                search_address
              elsif NAME_COLUMNS.key?(attribute)
                suggestions(PersonName, NAME_COLUMNS.fetch(attribute))
              else
                search_term || search_attribute
              end
    results.compact.map(&:strip).uniq
  end

  private

  def search_attribute
    form = resource_class.census_definition.form_fields
    field = form.fields.find { |key| key.is_a?(Symbol) && key.to_s == attribute }
    return [] unless field && form.search_value_lookup?(field)

    suggestions(resource_class.accessible_by(@ability, :read), field)
  end

  # @param column [Symbol] A column from the schedule form or a fixed mapping.
  def suggestions(source, column)
    source.ransack("#{column}_start": term).result.distinct.limit(15).pluck(column)
  end

  def search_term
    vocab = Vocabulary.controlled_attribute_for year, attribute

    return false unless vocab

    vocab.terms.ransack(name_start: term).result.distinct.limit(15).pluck('name')
  end

  def search_address
    transcription_addresses.ransack(street_address_cont: term).result.distinct.limit(15).map(&:address)
  end

  # @return [ActiveRecord::Relation<Address>] Addresses available for Census autocomplete.
  def transcription_addresses
    buildings = CensusRecords::TranscriptionBuildingScope.call(ability: @ability, resource_class:)
    Address.where(building_id: buildings.select(:id))
  end
end
