# frozen_string_literal: true

module CensusRecords
  # Interprets birth-year evidence from a single census appearance.
  class BirthYearEvidence
    # @return [Integer, nil] The year derived from infant fields and the census
    #   reference date. This applies only when the whole-year age is zero or missing.
    def infant_birth_year
      return unless record.age.nil? || record.age.zero?

      birth_year_from_infant_fields
    end

    # @return [Integer, nil] The year implied by a usable recorded age, or by
    #   a valid birth year or infant field when age evidence is unavailable.
    def implied_birth_year
      year = record.year
      # The integer column can cast malformed input on an unsaved record to zero.
      years_old = Integer(record.age_before_type_cast.to_s, 10, exception: false)
      return year - years_old if years_old&.between?(1, 120)
      return infant_birth_year || year if years_old == 0

      # The 1900 schedule records a birth year separately from the age.
      recorded_year = recorded_birth_year
      return recorded_year if recorded_year&.between?(year - 120, year)

      # The 1900 schedule recorded birth months for people of all ages.
      return if year == 1900 && !record.age_months&.between?(0, 12)

      birth_year_from_infant_fields
    end

    private

    attr_reader :record

    # @param record [CensusRecord] The appearance supplying the observations.
    def initialize(record:)
      @record = record
    end

    def recorded_birth_year
      record[:birth_year] if record.has_attribute?(:birth_year)
    end

    def birth_year_from_infant_fields
      year = record.year
      recorded_year = recorded_birth_year
      return recorded_year if recorded_year&.between?(year - 1, year)

      census_month, census_day = case year
                                when 1850, 1860, 1870, 1880, 1900 then [6, 1]
                                when 1910 then [4, 15]
                                when 1920 then [1, 1]
                                when 1930, 1940, 1950 then [4, 1]
                                else return
                                end
      month = record[:birth_month] if record.has_attribute?(:birth_month)
      months_old = record[:age_months] if record.has_attribute?(:age_months)

      # A birth in the census month could be in either year. Prefer the recorded age in months in that case.
      return month < census_month ? year : year - 1 if month&.between?(1, 12) && month != census_month
      return (Date.new(year, census_month, census_day) << months_old).year if months_old&.between?(0, 12)

      year - 1 if month == census_month
    end
  end
end
