# frozen_string_literal: true

# == Schema Information
#
# Table name: buildings
#
#  id                    :integer          not null, primary key
#  name                  :string           not null
#  year_earliest         :integer
#  year_latest           :integer
#  building_type_id      :integer
#  lat                   :decimal(15, 10)
#  lon                   :decimal(15, 10)
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  year_earliest_circa   :boolean          default(FALSE)
#  year_latest_circa     :boolean          default(FALSE)
#  address_house_number  :string
#  address_street_prefix :string
#  address_street_name   :string
#  address_street_suffix :string
#  stories               :float
#  annotations_legacy    :text
#  lining_type_id        :integer
#  frame_type_id         :integer
#  block_number          :string
#  created_by_id         :integer
#  reviewed_by_id        :integer
#  reviewed_at           :datetime
#  investigate           :boolean          default(FALSE)
#  investigate_reason    :string
#  notes                 :text
#  locality_id           :bigint
#  building_types_mask   :integer
#
# Indexes
#
#  index_buildings_on_building_type_id  (building_type_id)
#  index_buildings_on_created_by_id     (created_by_id)
#  index_buildings_on_frame_type_id     (frame_type_id)
#  index_buildings_on_lining_type_id    (lining_type_id)
#  index_buildings_on_locality_id       (locality_id)
#  index_buildings_on_reviewed_by_id    (reviewed_by_id)
#
# The regular Forge detail payload for an authorized building.
class BuildingSerializer < ApplicationSerializer
  # @param building [Building] The model authorized by the controller.
  # @param evidence [Buildings::LoadEvidence] Readable media and census households for this request.
  def initialize(building, evidence:)
    super(building)
    @evidence = evidence
    @fields = Buildings::DetailFields.new(building)
  end

  def serializable_hash
    {
      id: object.id,
      name: @fields.name,
      year_earliest: @fields.year_earliest,
      year_latest: @fields.year_latest,
      stories: @fields.stories,
      street_address: @fields.street_address,
      building_type_ids: object.building_type_ids,
      type: @fields.building_type,
      frame: @fields.frame,
      lining: @fields.lining,
      photo: @evidence.primary_photo_id,
      architects: @fields.architects,
      census_records: self.class.serialize_households(@evidence.census_households),
      latitude: object.latitude,
      longitude: object.longitude
    }
  end

  # @return [Hash, nil] Households grouped by census year, preserving their separate building origins.
  def self.serialize_households(households_by_year)
    households_by_year.presence&.transform_values do |households|
      households.map do |household|
        household.map do |row|
          definition = row.census_definition
          CensusRecordSerializer.new(row.decorate).serializable_hash.merge(
            jurisdiction: definition.jurisdiction, year: definition.year
          )
        end
      end
    end
  end
end
