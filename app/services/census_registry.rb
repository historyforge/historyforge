# frozen_string_literal: true

require 'date'

# The census definitions available to HistoryForge. Installation visibility is
# controlled separately through Setting and Ability.
class CensusRegistry
  FEDERAL_JURISDICTION = 'us'

  class << self
    delegate :all, :find, :for_jurisdiction, :years_for_jurisdiction, :for_year, :for_model, :for_form_fields,
             :legacy_federal, to: :default

    private

    def default
      DEFAULT
    end
  end

  # @return [Array<CensusDefinition>] All definitions ordered by reference date,
  #   with permanent identifiers breaking ties.
  attr_reader :all

  # @param definitions [Enumerable<CensusDefinition>] Explicit registrations.
  # @raise [ArgumentError] If any lookup key expected to be unique is repeated.
  def initialize(definitions)
    @all = definitions.sort_by { |definition| [definition.reference_date, definition.id] }.freeze
    @by_id = unique_index(@all, &:id)
    @by_jurisdiction = @all.group_by(&:jurisdiction).transform_values do |definitions|
      unique_index(definitions) { |definition| definition.year.to_s }
    end.freeze
    @by_year = @all.group_by { |definition| definition.year.to_s }.transform_values(&:freeze).freeze
    @by_model_name = unique_index(@all, &:model_name)
    @by_form_fields_name = unique_index(@all, &:form_fields_name)
    @legacy_federal = unique_index(@all.select(&:year_in_words)) { |definition| definition.year.to_s }
  end

  # @param id [String, Symbol] The permanent identifier.
  # @return [CensusDefinition, nil]
  def find(id)
    @by_id[id.to_s]
  end

  # @param jurisdiction [String, Symbol] The identifier of the census jurisdiction.
  # @param year [Integer, String] The census year.
  # @return [CensusDefinition, nil]
  def for_jurisdiction(jurisdiction, year)
    @by_jurisdiction.dig(jurisdiction.to_s, year.to_s)
  end

  # @param jurisdiction [String, Symbol] The identifier of the census jurisdiction.
  # @return [Array<Integer>] Registered years in reference-date order, regardless of site visibility.
  def years_for_jurisdiction(jurisdiction)
    definitions = @by_jurisdiction[jurisdiction.to_s]&.values || EMPTY
    definitions.map(&:year)
  end

  # @param year [Integer, String] The census year.
  # @return [Array<CensusDefinition>] The definitions in chronological order.
  def for_year(year)
    @by_year.fetch(year.to_s, EMPTY)
  end

  # @param model_or_record [Class<CensusRecord>, CensusRecord] A model class or record instance.
  # @return [CensusDefinition, nil]
  def for_model(model_or_record)
    model = model_or_record.is_a?(Class) ? model_or_record : model_or_record.class
    @by_model_name[model.name]
  end

  # @param config [Class<CensusFormFieldConfig>] The form configuration class.
  # @return [CensusDefinition, nil]
  def for_form_fields(config)
    @by_form_fields_name[config.name]
  end

  # @param year [Integer, String] A year from a legacy route, setting, or other year-only interface.
  # @return [CensusDefinition, nil] The original US federal definition for the year.
  def legacy_federal(year)
    @legacy_federal[year.to_s]
  end

  private

  def unique_index(definitions)
    definitions.each_with_object({}) do |definition, index|
      key = yield definition
      raise ArgumentError, "Duplicate census registration key: #{key.inspect}" if index.key?(key)

      index[key] = definition
    end.freeze
  end

  EMPTY = [].freeze

  # A spelled-out year marks the original federal definitions used by CensusYears.
  # Keep model and form names as strings for Rails autoloading and reloading.
  DEFAULT = new([
    CensusDefinition.new(id: 'us_federal_1850', jurisdiction: FEDERAL_JURISDICTION, year: 1850, reference_date: Date.new(1850, 6, 1).freeze,
                         name: '1850 US Federal Census', model_name: 'Census1850Record', association_name: :census1850_records,
                         form_fields_name: 'Census1850FormFields', route_key: 'census1850_records', year_in_words: 'eighteen_fifty'),
    CensusDefinition.new(id: 'us_federal_1860', jurisdiction: FEDERAL_JURISDICTION, year: 1860, reference_date: Date.new(1860, 6, 1).freeze,
                         name: '1860 US Federal Census', model_name: 'Census1860Record', association_name: :census1860_records,
                         form_fields_name: 'Census1860FormFields', route_key: 'census1860_records', year_in_words: 'eighteen_sixty'),
    CensusDefinition.new(id: 'us_federal_1870', jurisdiction: FEDERAL_JURISDICTION, year: 1870, reference_date: Date.new(1870, 6, 1).freeze,
                         name: '1870 US Federal Census', model_name: 'Census1870Record', association_name: :census1870_records,
                         form_fields_name: 'Census1870FormFields', route_key: 'census1870_records', year_in_words: 'eighteen_seventy'),
    CensusDefinition.new(id: 'us_federal_1880', jurisdiction: FEDERAL_JURISDICTION, year: 1880, reference_date: Date.new(1880, 6, 1).freeze,
                         name: '1880 US Federal Census', model_name: 'Census1880Record', association_name: :census1880_records,
                         form_fields_name: 'Census1880FormFields', route_key: 'census1880_records', year_in_words: 'eighteen_eighty'),
    CensusDefinition.new(id: 'us_federal_1900', jurisdiction: FEDERAL_JURISDICTION, year: 1900, reference_date: Date.new(1900, 6, 1).freeze,
                         name: '1900 US Federal Census', model_name: 'Census1900Record', association_name: :census1900_records,
                         form_fields_name: 'Census1900FormFields', route_key: 'census1900_records', year_in_words: 'nineteen_aught'),
    CensusDefinition.new(id: 'us_federal_1910', jurisdiction: FEDERAL_JURISDICTION, year: 1910, reference_date: Date.new(1910, 4, 15).freeze,
                         name: '1910 US Federal Census', model_name: 'Census1910Record', association_name: :census1910_records,
                         form_fields_name: 'Census1910FormFields', route_key: 'census1910_records', year_in_words: 'nineteen_ten'),
    CensusDefinition.new(id: 'us_federal_1920', jurisdiction: FEDERAL_JURISDICTION, year: 1920, reference_date: Date.new(1920, 1, 1).freeze,
                         name: '1920 US Federal Census', model_name: 'Census1920Record', association_name: :census1920_records,
                         form_fields_name: 'Census1920FormFields', route_key: 'census1920_records', year_in_words: 'nineteen_twenty'),
    CensusDefinition.new(id: 'us_federal_1930', jurisdiction: FEDERAL_JURISDICTION, year: 1930, reference_date: Date.new(1930, 4, 1).freeze,
                         name: '1930 US Federal Census', model_name: 'Census1930Record', association_name: :census1930_records,
                         form_fields_name: 'Census1930FormFields', route_key: 'census1930_records', year_in_words: 'nineteen_thirty'),
    CensusDefinition.new(id: 'us_federal_1940', jurisdiction: FEDERAL_JURISDICTION, year: 1940, reference_date: Date.new(1940, 4, 1).freeze,
                         name: '1940 US Federal Census', model_name: 'Census1940Record', association_name: :census1940_records,
                         form_fields_name: 'Census1940FormFields', route_key: 'census1940_records', year_in_words: 'nineteen_forty'),
    CensusDefinition.new(id: 'us_federal_1950', jurisdiction: FEDERAL_JURISDICTION, year: 1950, reference_date: Date.new(1950, 4, 1).freeze,
                         name: '1950 US Federal Census', model_name: 'Census1950Record', association_name: :census1950_records,
                         form_fields_name: 'Census1950FormFields', route_key: 'census1950_records', year_in_words: 'nineteen_fifty')
  ])

  private_constant :DEFAULT, :EMPTY
end
