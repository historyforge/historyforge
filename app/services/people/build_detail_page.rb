# frozen_string_literal: true

module People
  # Assembles the HTML presentation from the viewer's authorized census evidence.
  module BuildDetailPage
    # Check links in the same statement as the Person lookup. A link can point
    # to unpublished content, so the view model still authorizes each collection.
    # @param id [String, Integer] Person ID from the detail route.
    # @return [Person] Person with four boolean link flags. The caller must authorize it.
    # @raise [ActiveRecord::RecordNotFound] if the person does not exist.
    def self.find_person(id)
      Person.select(<<~SQL.squish).find(id)
        people.*,
        EXISTS (SELECT 1 FROM people_photographs WHERE person_id = people.id) AS linked_photos,
        EXISTS (SELECT 1 FROM audios_people WHERE person_id = people.id) AS linked_audios,
        EXISTS (SELECT 1 FROM people_videos WHERE person_id = people.id) AS linked_videos,
        EXISTS (SELECT 1 FROM narratives_people WHERE person_id = people.id) AS linked_narratives
      SQL
    end

    # @param person [Person] The record from {.find_person}, authorized by the caller.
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
