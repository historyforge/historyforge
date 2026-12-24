# frozen_string_literal: true

module CensusRecords
  # Numeric codes that record an unknown answer instead of a literal quantity.
  module UnknownCodes
    CODES = {
      age: 999, age_months: 999, birth_month: 999, marriage_month: 999,
      attended_school: 999, years_married: 999, home_value: -1, personal_value: -1
    }.freeze

    # @param field [String, Symbol] The recorded Census field.
    # @param value [Object] Its raw value. A blank value is not an unknown code.
    # @return [Boolean]
    def self.unknown?(field, value)
      value.is_a?(Numeric) && CODES[field.to_sym] == value
    end
  end
end
