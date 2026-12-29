# frozen_string_literal: true

module People
  # Prepares the census rows and households a caller has authorized for a Person.
  class LoadCensusEvidence
    # The person's visible census rows and household results keyed by those rows.
    Result = Data.define(:census_records, :census_households)

    # @param records [Array<CensusRecord>] All appearances for the person, before visibility checks.
    # @param readable [Proc] Returns whether a census appearance or household peer is visible.
    # @param household_loader [#call] Loads a household for each readable appearance.
    #   The API uses full rows. HTML supplies its own read-only projection.
    # @return [Result] Visible evidence with linked household people preloaded.
    def self.call(records:, readable:, household_loader: CensusHousehold)
      new(records:, readable:, household_loader:).call
    end

    def initialize(records:, readable:, household_loader:)
      @records = records
      @readable = readable
      @household_loader = household_loader
    end

    # @return [Result] Authorized rows and households with linked people ready for rendering.
    def call
      census_records = @records.select(&@readable)
      census_households = census_records.index_with { |record| @household_loader.call(record:, readable: @readable) }
      members = census_households.values.flat_map(&:members).select(&:person_id)
      ActiveRecord::Associations::Preloader.new(records: members, associations: :person).call
      Result.new(census_records:, census_households:)
    end
  end
end
