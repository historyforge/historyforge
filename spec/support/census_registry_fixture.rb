# frozen_string_literal: true

module CensusRegistryFixture
  # Exercise every lookup against one validated set of registrations. The
  # synthetic schedule borrows a real table and its matching form configuration.
  # It replaces that registration for this example so model identity stays unique.
  def register_state_census(year: 1910)
    original = CensusYears.class_for(1940).census_definition
    state = original.with(
      id: "us_ny_test_#{year}", jurisdiction: 'us-ny', year:, year_in_words: nil,
      name: "#{year} New York State Census", reference_date: Date.new(year, 6, 1)
    )
    use_census_registry(CensusRegistry.all.excluding(original) + [state])
    state
  end

  def use_census_registry(definitions)
    registry = CensusRegistry.new(definitions)
    allow(CensusRegistry).to receive(:default).and_return(registry)
  end
end
