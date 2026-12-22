# frozen_string_literal: true

module CensusRecords
  # Formats recorded values for the read-only form, search output, and legacy JSON.
  class DisplayFields
    YES_FIELDS = %w[foreign_born father_foreign_born mother_foreign_born can_read can_write can_speak_english unemployed
                    blind deaf_dumb has_radio lives_on_farm lives_on_3_acres can_read_write idiotic insane maimed
                    cannot_read cannot_write just_married homemaker income_plus pauper convict cannot_read_write
                    worked_yesterday veteran residence_1935_farm private_work institutional_work public_work
                    seeking_work had_job had_unearned_income veteran_dead soc_sec deductions
                    newlyweds item_20_entries veteran_other veteran_ww1 veteran_ww2 finished_grade
                    same_house_1949 on_farm_1949 same_county_1949 employed_absent worked_last_week
                    multi_marriage full_citizen denied_citizen].freeze
    CODED_FIELDS = %w[race marital_status sex naturalized_alien employment worker_class
                     owned_or_rented mortgage farm_or_house civil_war_vet war_fought].freeze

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
      key = field.to_s
      case key
      when 'name' then name
      when 'age' then age
      when 'birth_month' then birth_month
      when 'locality', 'locality_id' then locality
      when 'census_scope' then census_scope
      when 'attended_school' then attended_school
      when *YES_FIELDS then 'Yes' if recorded(key)
      when *CODED_FIELDS then coded_value(key)
      else recorded(key)
      end
    end

    def name
      RecordDisplayName.call(first_name: record.first_name, middle_name: record.middle_name, last_name: record.last_name,
                             name_prefix: record.name_prefix, name_suffix: record.name_suffix)
    end

    # @return [Integer, String, nil] Recorded years, infant months, or the schedule's unknown value.
    def age
      years = record.age
      return 'Un.' if years == 999
      return years&.positive? ? years : '<1' if record.year == 1950

      months = recorded(:age_months)
      return years unless months

      years.blank? ? "#{months}mo" : "#{years}y #{months}mo"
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
      month = recorded(:birth_month)
      return if month.nil?

      record.year == 1950 ? month : Date::MONTHNAMES[month.to_i]
    end

    def attended_school
      return unless record.respond_to?(:attended_school?) && record.attended_school?
      return 'Yes' unless record.year == 1900

      months = record.attended_school
      months == 1 ? '1 month' : "#{months} months"
    end

    def coded_value(field)
      return unless record.respond_to?(field)

      code = record.public_send(field)
      return '' if code.blank?
      return unless code.respond_to?(:downcase)

      I18n.t("#{field}.#{code.downcase.gsub(/\W/, '')}", scope: 'census_codes', default: code)
    end

    def recorded(field)
      record.public_send(field) if record.respond_to?(field)
    end
  end
end
