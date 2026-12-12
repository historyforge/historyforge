# frozen_string_literal: true

module People
  module CensusEstimates
    # @param records [Enumerable<CensusRecord>] Appearances to use as observations.
    # @return [Integer, nil] The median implied birth year rounded down when
    #   needed, or nil when no appearance has usable evidence.
    def self.birth_year(records:)
      observations = records.filter_map(&:implied_birth_year).sort
      return if observations.empty?

      # For an even number of observations, round the midpoint down to the earlier year.
      (observations[(observations.length - 1) / 2] + observations[observations.length / 2]) / 2
    end

    # @param records [Enumerable<CensusRecord>] Appearances in the caller's preferred order.
    # @return [String, nil] The first non-nil recorded birthplace.
    def self.birthplace(records:)
      records.find { |record| record.pob }&.pob
    end
  end
end
