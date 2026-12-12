# frozen_string_literal: true

module People
  module CensusEstimates
    def self.birth_year(records:)
      observations = records.filter_map(&:implied_birth_year).sort
      return if observations.empty?

      # For an even number of observations, round the midpoint down to the earlier year.
      (observations[(observations.length - 1) / 2] + observations[observations.length / 2]) / 2
    end

    def self.birthplace(records:)
      records.find { |record| record.pob }&.pob
    end
  end
end
