# frozen_string_literal: true

module People
  # Assembles the HTML presentation from the viewer's authorized census evidence.
  module BuildDetailPage
    # @param person [Person] The record authorized by the caller.
    # @param census_readable [Proc] Checks both year and record access for related rows.
    # @return [ShowViewModel] The person's detail page.
    def self.call(person:, census_readable:, ability:, url_options:)
      records = LoadDetailCensusRecords.call(person:)
      evidence = LoadCensusEvidence.call(records:, readable: census_readable, household_loader: DetailPageHousehold)
      ActiveRecord::Associations::Preloader.new(records: evidence.census_records, associations: %i[building locality]).call
      ShowViewModel.new(person:, evidence:, has_census_records: records.any?, ability:, census_readable:, url_options:)
    end
  end
end
