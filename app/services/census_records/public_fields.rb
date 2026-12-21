# frozen_string_literal: true

module CensusRecords
  # Exposes the schedule's public detail fields and retains their stored values.
  # Form predicates on supplemental questions apply equally to public exports.
  class PublicFields
    LOCATION = %i[state county city post_office].freeze
    LOCATOR = %i[ward enum_dist page_number page_side line_number dwelling_number family_id
                 institution institution_name institution_type].freeze
    SCOPE_FIELDS = (LOCATION + LOCATOR).freeze
    RESEARCH = %i[notes locality_id building_id person_id street_house_number street_prefix
                  street_name street_suffix apartment_number ensure_building foreign_born].freeze
    UNKNOWN_CODES = { age: 999, age_months: 999, birth_month: 999, home_value: -1 }.freeze

    # @param record [CensusRecord] A record whose read permission was already checked.
    def initialize(record)
      @record = record
      @definition = record.census_definition
      @options = @definition.form_fields.inputs
    end

    # @return [Hash{Symbol => Hash}] Stable field keys mapped to label, decoded
    #   value, raw value, and any available transcription guidance.
    def attributes
      visible_fields.index_with do |field|
        raw = @record[field]
        {
          label: label(field),
          value: decoded(field, raw),
          raw:,
          guidance: Translator.hint(@record.class, field)
        }
      end
    end

    # @return [Hash] Source geography or locator values present on the record.
    def source_values(keys)
      (visible_fields & keys).index_with { |field| @record[field] }.compact_blank
    end

    def label(field)
      @options.dig(field, :label) || Translator.label(@record.class, field)
    end

    # @return [Object, nil] The decoded answer, or nil for unavailable or blank data.
    def value(field)
      decoded(field, @record[field]) if visible_fields.include?(field)
    end

    # @return [Boolean] Whether the schedule gives this field the requested historical meaning.
    def role?(field, role)
      @options.dig(field, :source_role) == role
    end

    private

    def visible_fields
      @visible_fields ||= ([:state] + @options.keys.grep(Symbol) - RESEARCH).select { |field| visible?(field) }
    end

    def visible?(field)
      return false unless @record.has_attribute?(field)

      options = @options.fetch(field, {})
      return false if options[:if] || (options[:edit_only] && SCOPE_FIELDS.exclude?(field))

      options[:record_if].nil? || options[:record_if].call(@record)
    end

    def decoded(field, raw)
      options = @options.fetch(field, {})
      case raw
      when true then 'Yes'
      when false then 'No'
      when Numeric then decoded_number(field, raw, options)
      when String then decoded_text(field, raw, options)
      else raw
      end
    end

    def decoded_number(field, raw, options)
      return 'Unknown' if UNKNOWN_CODES[field] == raw
      return 'Under one year' if field == :age && raw.zero? && @definition.age_decoder == :zero_is_under_one

      choice_label(raw, options) || raw
    end

    def choice_label(raw, options)
      collection = options[:collection]
      return unless collection.is_a?(Array) && collection.first.is_a?(Array)

      collection.find { |_label, value| value == raw }&.first
    end

    def decoded_text(field, raw, options)
      return raw if raw.empty?

      code = options[:coded]
      return choice_label(raw, options) || raw unless code

      Translator.option(code.is_a?(Symbol) ? code : field, raw) || raw
    end
  end
end
