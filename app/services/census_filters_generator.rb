# frozen_string_literal: true

# Converts the census form into a format consumable by the "advanced search" filter button
# using JBuilder object passed in as json
class CensusFiltersGenerator
  QUERY_NAMES = { pob: 'pob', pob_father: 'pob_father', pob_mother: 'pob_mother' }.freeze

  def self.generate(json, config)
    new(json, config).render
  end

  def initialize(json, config)
    @json = json
    @config = config
    @klass = config.census_record_class
  end

  def render
    output_header_fields
    config.each_search_detail_field { |field, options| add_field(field, options) }
    output_footer_fields
    json
  end

  private

  attr_reader :json, :klass, :config

  def add_field(field, options)
    if options[:collection]
      collection = options[:coded] ? coded_collection(field, options) : options[:collection]
      collection += [['Other', CensusRecord::RACE_WRITE_IN_FILTER]] if field == :race && klass.race_write_in_filter
      collection += [['Left blank', 'blank']] if klass.type_for_attribute(field.to_s).type == :string
      AttributeBuilder.collection(json, field, klass:, collection:)
      if klass.income_amount_fields.include?(field)
        AttributeBuilder.number(json, :"#{field}_amount", klass:, sortable: false,
                                label: "#{Translator.filter(klass, field)} (amount in dollars)")
      end
      return
    end

    case options[:as]
    when :number, :integer
      AttributeBuilder.number(json, field, klass:)
    when :boolean
      AttributeBuilder.boolean(json, field, klass:)
    when :radio_buttons, :radio_buttons_other
      AttributeBuilder.enumeration(json, klass, field)
    else
      text_filter(field, query_name: QUERY_NAMES[field])
    end
  end

  def text_filter(field, **options)
    if config.search_value_lookup?(field)
      options[:query_value_lookup] = %i[first_name middle_name last_name].include?(field) ? 'name' : 'list'
    end
    AttributeBuilder.text(json, field, klass:, **options)
  end

  def coded_collection(field, options)
    choices = options[:collection]
    choices = choices + ['unknown'] if klass.income_amount_fields.include?(field)
    choices = choices + ['Un'] if klass == Census1940Record && field == :wages_or_salary
    choices.map do |item|
      code = item.downcase == item ? item.capitalize : item
      translated_code = field == :race && @klass.respond_to?(:translate_race_code) ? @klass.translate_race_code(code) : code
      attribute = options[:coded].is_a?(Symbol) ? options[:coded] : field
      label = Translator.option attribute, item
      translated_code == label ? label : ["#{translated_code.gsub('_', ' ')} - #{label}", code]
    end
  end

  def output_header_fields
    AttributeBuilder.collection(json, 
                                :locality_id, 
                                klass:,
                                choices: Locality.all.map { |locality| [locality.name, locality.id] },
                                query_name: 'locality')
    json.name do
      json.type 'text'
      json.label 'Name'
      json.query_name 'name'
      json.scopes do
        json.name_cont 'fuzzy matches'
        json.name_start 'starts with'
        json.name_end 'ends with'
      end
      json.sortable 'name'
    end
    text_filter(:first_name)
    text_filter(:middle_name)
    text_filter(:last_name)
    json.census_scope do
      json.label 'Census Schedule'
      json.sortable 'census_scope'
    end
    AttributeBuilder.number(json, :page_number, klass:)
    AttributeBuilder.enumeration(json, klass, :page_side) if config.inputs.key?(:page_side)
    AttributeBuilder.number(json, :line_number, sortable: false, klass:)
    text_filter(:county)
    text_filter(:city)
    # Ward remains searchable in 1880 and 1950, where the form omits it.
    AttributeBuilder.number(json, :ward, klass:) if config.inputs.key?(:ward) || [1880, 1950].include?(klass.year)
    AttributeBuilder.number(json, :enum_dist, klass:, query_name: 'enum') if config.inputs.key?(:enum_dist)
    if config.inputs.key?(:institution_name)
      AttributeBuilder.text(json, :institution_name, klass:, blank_filters: true)
      AttributeBuilder.text(json, :institution_type, klass:)
    end
    text_filter(:institution) if config.inputs.key?(:institution)
    AttributeBuilder.text(json, :street_address, klass:, query_name: 'address')
    text_filter(:street_name, query_name: 'street')
    # Keep the 1950 dwelling number filter for existing searches.
    text_filter(:dwelling_number) if config.inputs.key?(:dwelling_number) || klass.year == 1950
    text_filter(:family_id)
  end

  def output_footer_fields
    AttributeBuilder.boolean(json, :foreign_born, klass:)
    AttributeBuilder.text(json, :notes, klass:)
  end
end
