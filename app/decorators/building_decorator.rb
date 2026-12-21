# frozen_string_literal: true

# Adapts Building fields requested by the Buildings grid.
class BuildingDecorator < ApplicationDecorator
  delegate :building_type, :addresses, :street_address, :year_earliest, :year_latest,
           :name, :architects, :lining, :frame, :stories, to: :detail_fields

  alias type building_type

  def description = object.description&.body

  def locality = object.locality&.name || 'None'

  def historical_addresses
    object.addresses.reject(&:is_primary).map(&:address).join(', ')
  end

  def address_house_number = object.address.house_number

  def address_prefix = object.address.prefix

  def address_street_name = object.address.name

  def address_suffix = object.address.suffix

  def photo
    return evidence.primary_photo_id if evidence

    object.photos.first&.id
  end

  # @return [Hash, nil] Household data when requested as a Buildings grid column.
  def census_records
    BuildingSerializer.serialize_households(evidence&.census_households || object.resident_households_by_year)
  end

  private

  def detail_fields = @detail_fields ||= Buildings::DetailFields.new(object)

  def evidence = @options&.fetch(:evidence, nil)
end
