# frozen_string_literal: true

module People
  # Prepares the census rows and households a caller has authorized for a Person.
  class LoadCensusEvidence
    # The person's visible census rows and household results keyed by those rows.
    Result = Data.define(:census_records, :census_households)

    # @param person [Person] The person whose appearances are being presented.
    # @param readable [Proc] Returns whether a census appearance or household peer is visible.
    # @return [Result] Visible evidence with linked household people preloaded.
    def self.call(person:, readable:)
      new(person:, readable:).call
    end

    def initialize(person:, readable:)
      @person = person
      @readable = readable
    end

    # @return [Result] Authorized rows and households with linked people ready for rendering.
    def call
      census_records = @person.census_records.select(&@readable)
      census_households = census_records.index_with { |record| CensusHousehold.call(record:, readable: @readable) }
      members = census_households.values.flat_map(&:members).select(&:person_id)
      ActiveRecord::Associations::Preloader.new(records: members, associations: :person).call
      Result.new(census_records:, census_households:)
    end
  end
end
