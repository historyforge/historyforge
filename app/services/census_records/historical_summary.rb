# frozen_string_literal: true

module CensusRecords
  # Summarizes the answers available on one transcription. The topics follow
  # the record's field definitions, including any row-specific applicability.
  class HistoricalSummary
    MISSING = %w[blank unknown un un. illegible unreadable n/a na x ? -].freeze
    HOUSEHOLD_ROLES = %w[wife husband spouse son daughter child brother sister mother father grandson granddaughter].freeze
    WORKPLACES = { 'grocery' => 'in a grocery', 'grocery store' => 'in a grocery store',
                   'hotel' => 'in a hotel', 'farm' => 'on a farm' }.freeze
    PREVIOUS_WEEK = {
      'working' => 'worked the previous week',
      'keeping house' => 'kept house the previous week',
      'unable to work' => 'was unable to work the previous week'
    }.freeze
    CITIZENSHIP = {
      'alien' => 'was listed as a noncitizen',
      'papers' => 'had filed first papers for citizenship',
      'naturalized' => 'had become a naturalized citizen',
      'american citizen' => 'was listed as a US citizen',
      'yes' => 'had become a naturalized citizen',
      'no' => 'was listed as not naturalized'
    }.freeze

    # @param fields [PublicFields] The source fields available on this row.
    # @param place [String, nil] The geography recorded in the census scope.
    # @param locality [String, nil] HistoryForge locality when the source has no municipality.
    def initialize(name:, definition:, place:, locality:, fields:)
      @name = name
      @definition = definition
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
      "The #{@definition.name} lists #{who}#{household_role}#{where_recorded}.".sub(/,\.$/, '.')
    end

    def household_role
      relation = answer(:relation_to_head)&.downcase
      return unless relation
      return ' as head of household' if relation == 'head'
      return " as the household head’s #{relation}" if HOUSEHOLD_ROLES.include?(relation)

      " as a #{relation}" if %w[boarder lodger servant].include?(relation)
    end

    def birthplaces
      birthplace = answer(:pob)
      father = answer(:pob_father)
      mother = answer(:pob_mother)
      if father && mother && father.casecmp?(mother)
        return "The entry says #{subject} and both parents were born in #{birthplace}." if birthplace&.casecmp?(father)

        parents = "both of #{subject}’s parents were born in #{father}"
      else
        parents = [("the father was born in #{father}" if father), ("the mother was born in #{mother}" if mother)].compact.to_sentence.presence
      end
      born = "#{subject} was born in #{birthplace}" if birthplace
      details = [born, parents].compact.join(' and ')
      "The entry says #{details}." if details.present?
    end

    def work
      job = work_phrase
      time_out = time_without_work
      return "The census describes #{subject} as #{job}#{", with #{time_out}" if time_out}." if job
      return "The census records #{time_out} for #{subject}." if time_out

      activity = PREVIOUS_WEEK[answer(:activity_last_week)&.downcase]
      "The census reports that #{subject} #{activity}." if activity
    end

    def work_phrase
      occupation = answer(:occupation)
      employment = answer(:worker_class) || answer(:employment)
      independent = employment&.downcase.in?(['own account', 'own business'])
      return ('self-employed' if independent) if occupation.nil? || occupation.casecmp?('none')
      return occupation.downcase if %w[retired unemployed].include?(occupation.downcase)

      occupation = occupation.sub(/\Amanufacturer (?!of\b)(.+)\z/i) { "manufacturer of #{Regexp.last_match(1).downcase}" }
      occupation = lower_job_terms(occupation)
      occupation = "self-employed #{occupation}" if independent
      industry = answer(:industry)
      setting = industry ? WORKPLACES.fetch(industry.downcase) { "in #{lower_job_terms(industry)}" } : nil
      article = occupation.match?(/\A[aeiou]/i) ? 'an' : 'a'
      [article, occupation, setting].compact.join(' ')
    end

    def lower_job_terms(text)
      text.gsub(/\b\p{Lu}\p{Ll}*\b/) { |word| word.length == 1 ? word : word.downcase }
    end

    def time_without_work
      months = positive_integer(:unemployed_months, 12)
      return "#{months} #{'month'.pluralize(months)} not employed" if months

      weeks = positive_integer(:unemployed_weeks_1909, 52)
      "#{weeks} #{'week'.pluralize(weeks)} out of work in 1909" if weeks
    end

    def additional_context
      context = residence
      return "The entry reports #{context}." if context

      migration = immigration
      return "The census reports that #{subject} #{migration}." if migration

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
      arrival = historical_year(:year_immigrated)
      naturalization = historical_year(:year_naturalized)
      details = []
      details << "immigrated to the United States in #{arrival}" if arrival
      if naturalization
        details << "was naturalized in #{naturalization}"
      else
        status = CITIZENSHIP[answer(:naturalized_alien)&.downcase]
        details << status if status
      end
      details.to_sentence.presence
    end

    def subject
      answer(:last_name) || @name || 'the individual'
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

    def historical_year(field)
      year = positive_integer(field, @definition.year)
      year if year && year >= 1000
    end

    def answer(field)
      value = @fields.value(field)
      value if value.is_a?(String) && value.present? && MISSING.exclude?(value.strip.downcase)
    end
  end
end
