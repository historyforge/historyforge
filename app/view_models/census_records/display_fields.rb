# frozen_string_literal: true

module CensusRecords
  # Formats recorded values for household displays, search output, and legacy JSON.
  class DisplayFields
    attr_reader :record

    # @param record [CensusRecord] The authorized row supplying original values.
    def initialize(record)
      @record = record
    end

    # @param columns [Array<String>] Supported export fields in header order.
    # @return [Array] Their display values, including blank cells.
    def self.values(record, columns)
      fields = new(record)
      columns.map { |column| fields.value(column) }
    end

    # @param field [String, Symbol] A field selected by a trusted form, serializer, or field list.
    # @return [Object, nil] The formatted value, or nil if absent from this schedule.
    def value(field)
      key = field.to_sym
      case key
      when :name then name
      when :age then age
      when :birth_month then birth_month
      when :locality, :locality_id then locality
      when :census_scope then census_scope
      when :attended_school then attended_school
      else display_value(key)
      end
    end

    def name
      RecordDisplayName.call(first_name: record.first_name, middle_name: record.middle_name, last_name: record.last_name,
                             name_prefix: record.name_prefix, name_suffix: record.name_suffix)
    end

    # @return [Integer, String, nil] Recorded years, infant months, or the schedule's unknown value.
    def age
      years = record.age
      return 'Un.' if UnknownCodes.unknown?(:age, years)
      return '<1' if infant_age_recorded?
      return years if record.year == 1950

      months = recorded(:age_months)
      return years || 'Un.' if UnknownCodes.unknown?(:age_months, months)
      return years unless months

      years.blank? ? "#{months}mo" : "#{years}y #{months}mo"
    end

    # In 1950 an infant's recorded birth month stands in for a missing age.
    def infant_age_recorded?
      record.year == 1950 && (record.age == 0 || (record.age.nil? && (1..12).cover?(record.birth_month)))
    end

    def locality = record.locality&.short_name

    def census_scope
      parts = []
      parts << "Ward #{record.ward} " if record.ward.present?
      parts << "ED #{record.enum_dist} " if record.respond_to?(:enum_dist)
      parts << "Sheet #{record.page_number}#{record.try(:page_side)} ##{record.line_number}"
      parts.join
    end

    private

    def birth_month
      month = record[:birth_month] if record.has_attribute?(:birth_month)
      return 'Un.' if UnknownCodes.unknown?(:birth_month, month)
      return if month.nil?

      record.year == 1950 ? month : Date::MONTHNAMES[month.to_i]
    end

    def attended_school
      return unless record.respond_to?(:attended_school?) && record.attended_school?
      return 'Yes' unless record.year == 1900

      months = record.attended_school
      return 'Un.' if UnknownCodes.unknown?(:attended_school, months)

      months == 1 ? '1 month' : "#{months} months"
    end

    def display_value(field)
      return unless record.respond_to?(field)

      raw = record.public_send(field)
      return (raw ? 'Yes' : nil) if record.class.type_for_attribute(field.to_s).type == :boolean
      return 'Un.' if UnknownCodes.unknown?(field, raw)

      namespace = form_fields&.display_code_for(field)
      return raw unless namespace
      return '' if raw.blank?
      return unless raw.respond_to?(:downcase)

      Translator.option(namespace, raw) || raw
    end

    def form_fields
      @form_fields ||= record.census_definition&.form_fields
    end

    def recorded(field)
      record.public_send(field) if record.respond_to?(field)
    end
  end
end
