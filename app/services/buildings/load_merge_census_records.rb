# frozen_string_literal: true

module Buildings
  # Loads the direct census links used by a Building merge preview.
  class LoadMergeCensusRecords
    # The preview is authorized separately from ordinary Census pages and shows
    # the direct links from every federal year handled by the merge transaction.
    # @param buildings [Array<Building>] Both buildings in an authorized merge preview.
    # @return [Hash<Integer, Array<CensusRecord>>] Rows in census order keyed by building ID.
    def self.call(buildings:)
      ids = buildings.map(&:id)
      records = CensusYears.map do |year|
        CensusRecord.for_year(year).where(building_id: ids).in_census_order.order(:id).to_a
      end
      records.flatten(1).group_by(&:building_id)
    end
  end
end
