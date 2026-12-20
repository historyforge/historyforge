# frozen_string_literal: true

class BuildingDecorator < ApplicationDecorator
  def building_type
    object.building_types.map(&:name).map(&:capitalize).join('/') || 'Unknown'
  end

  alias type building_type

  def description = object.description&.body

  def locality = object.locality&.name || 'None'

  def addresses = @addresses ||= object.addresses.sort

  def historical_addresses
    object.addresses.reject(&:is_primary).map(&:address).join(', ')
  end

  def street_address = object.primary_street_address

  def address_house_number = object.address.house_number

  def address_prefix = object.address.prefix

  def address_street_name = object.address.name

  def address_suffix = object.address.suffix

  def year_earliest = year_phrase(object.year_earliest, object.year_earliest_circa)

  def year_latest = year_phrase(object.year_latest, object.year_latest_circa)

  def year_phrase(year, circa)
    return (circa ? 'Unknown' : '') if year.blank?
    return "#{year} (ca.)" if circa

    year
  end

  def name = object.name || object.street_address

  def architects = object.architects&.map(&:name)&.join(', ')

  def photo
    return evidence.primary_photo_id if evidence

    object.photos.first&.id
  end

  def lining = object.lining_type&.name&.capitalize

  def frame = object.frame_type&.name&.capitalize

  def stories
    return nil if object.stories.blank?

    (object.stories % 1).zero? ? object.stories.to_i : object.stories
  end

  # @return [Hash, nil] Serialized household records by year. Forge requests can opt into record links.
  def census_records
    households_by_year = evidence&.census_households || object.resident_households_by_year
    households_by_year.presence&.transform_values do |households|
      households.map do |household|
        household.map do |row|
          record = CensusRecordSerializer.new(row.decorate).as_json
          if @options&.fetch(:include_census_links, false)
            href = Rails.application.routes.url_helpers.polymorphic_path(row, script_name: @options[:script_name])
            record[:href] = href
          end
          record
        end
      end
    end
  end

  private

  def evidence = @options&.fetch(:evidence, nil)
end
