# frozen_string_literal: true

module Buildings
  # Labels a building choice against the date of a Census transcription.
  class CensusAddressLabel
    # @param addresses [Enumerable<Address>] Recorded addresses for the building.
    # @param year [Integer] The Census year.
    # @return [String, nil] The applicable address, or the earliest recorded
    #   address with its date when it postdates the Census. Nil if no addresses exist.
    def self.call(addresses:, year:)
      eligible = addresses.select { |address| address.year.nil? || address.year <= year }.min
      return eligible.address if eligible

      addresses.min_by { |address| [address.year, address.id || Float::INFINITY] }&.address_with_year
    end
  end
end
