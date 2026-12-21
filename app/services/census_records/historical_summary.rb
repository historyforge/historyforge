# frozen_string_literal: true

module CensusRecords
  # Summarizes the answers available on one transcription. The topics follow
  # the record's field definitions, including any row-specific applicability.
  class HistoricalSummary
    MISSING = %w[blank unknown un un. illegible unreadable n/a na x ? -].freeze

    # @param fields [PublicFields] The source fields available on this row.
    # @param place [String, nil] The geography recorded in the census scope.
    # @param locality [String, nil] HistoryForge locality when the source has no municipality.
    def initialize(name:, census_name:, place:, locality:, fields:)
      @name = name
      @census_name = census_name
      @place = place
      @locality = locality
      @fields = fields
    end

    # @return [String] A compact narrative that attributes each detail to the census.
    def call
      locality = "HistoryForge files this entry under #{@locality}." if @locality.present?
      [introduction, birthplaces, work, additional_context, locality].compact.join(' ')
    end

    private

    def introduction
      who = @name || 'an unnamed individual'
      age = age_text
      who = "#{who}, #{age == 'under one year' ? age : "age #{age}"}," if age
      where_recorded = " in #{@place}" if @place.present?
      "The #{@census_name} lists #{who}#{household_role}#{where_recorded}.".sub(/,\.$/, '.')
    end

    def household_role
      relation = answer(:relation_to_head)
      return unless relation
      return ' as head of household' if relation.casecmp?('head')

      " with the household relationship recorded as “#{relation}”"
    end

    def birthplaces
      birthplace = answer(:pob)
      father = answer(:pob_father)
      mother = answer(:pob_mother)
      births = []
      births << "#{birthplace} as the birthplace" if birthplace
      if father && mother && father.casecmp?(mother)
        births << "#{father} as the birthplace of both parents"
      else
        births << "#{father} as the father’s birthplace" if father
        births << "#{mother} as the mother’s birthplace" if mother
      end
      "The entry gives #{births.to_sentence}." if births.any?
    end

    def work
      occupation = answer(:occupation)
      occupation = nil if occupation&.casecmp?('none')
      observations = []
      observations << "the occupation as “#{occupation}”" if occupation
      status = work_status
      observations << status if status
      "It records #{observations.to_sentence}." if observations.any?
    end

    def work_status
      months = positive_integer(:unemployed_months, 12)
      return "#{months} #{'month'.pluralize(months)} not employed" if months

      weeks = positive_integer(:unemployed_weeks_1909, 52)
      return "#{weeks} #{'week'.pluralize(weeks)} out of work in 1909" if weeks

      activity = answer(:activity_last_week)
      return "the preceding week’s activity as “#{activity}”" if activity

      employment = answer(:worker_class) || answer(:employment)
      "class of work as “#{employment}”" if employment
    end

    def additional_context
      context = residence
      return "The entry reports #{context}." if context

      migration = immigration
      return "The entry records #{migration}." if migration

      household = [marriage, tenure || real_estate, radio].compact.first(2)
      "The entry also records #{household.to_sentence}." if household.any?
    end

    def residence
      town = answer(:residence_1935_town)
      return 'the same home in 1935' if town&.casecmp?('same house')
      return 'the same locality in 1935' if town&.casecmp?('same place')

      town = 'a rural area' if town&.casecmp?('r')
      past_place = [town, answer(:residence_1935_county), answer(:residence_1935_state)].compact.join(', ')
      return "residence in #{past_place} in 1935" if past_place.present?

      'the same home in 1949' if @fields.value(:same_house_1949) == 'Yes'
    end

    def immigration
      citizenship = answer(:naturalized_alien)
      arrival = positive_integer(:year_immigrated)
      naturalization = positive_integer(:year_naturalized)
      details = []
      details << "#{arrival} as the year of immigration" if arrival
      if naturalization
        details << "#{naturalization} as the year of naturalization"
      elsif citizenship
        details << "the citizenship response as “#{citizenship}”"
      end
      details.to_sentence.presence
    end

    def marriage
      years = positive_integer(:years_married) if @fields.role?(:years_married, :marriage_duration)
      return "#{years} #{'year'.pluralize(years)} of marriage" if years

      age = positive_integer(:age_married, 130)
      "an age of #{age} at first marriage" if age
    end

    def tenure
      case answer(:owned_or_rented)&.downcase
      when 'owned' then 'an owned home'
      when 'rented' then 'a rented home'
      end
    end

    def real_estate
      value = @fields.value(:home_value) if @fields.role?(:home_value, :real_estate_value)
      return unless value.is_a?(Numeric) && value.positive?

      amount = ActiveSupport::NumberHelper.number_to_currency(value, precision: 0)
      "real estate valued at #{amount}"
    end

    def radio
      'a radio in the household' if @fields.value(:has_radio) == 'Yes'
    end

    def age_text
      years = @fields.value(:age)
      months = @fields.value(:age_months)
      return 'under one year' if years == 'Under one year'

      parts = []
      if years.is_a?(Integer) && years.between?(0, 130)
        parts << (months.is_a?(Integer) ? "#{years} #{'year'.pluralize(years)}" : years.to_s)
      end
      parts << "#{months} #{'month'.pluralize(months)}" if months.is_a?(Integer) && months.between?(0, 12)
      parts.join(' and ').presence
    end

    def positive_integer(field, maximum = Float::INFINITY)
      value = Integer(@fields.value(field).to_s, 10, exception: false)
      value if value&.between?(1, maximum)
    end

    def answer(field)
      value = @fields.value(field)
      value if value.is_a?(String) && value.present? && MISSING.exclude?(value.strip.downcase)
    end
  end
end
