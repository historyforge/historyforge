# frozen_string_literal: true

class BuildingIndexSerializer < ApplicationSerializer
  def initialize(building, url_options:)
    super(building)
    @url_options = url_options
  end

  def serializable_hash
    { id:, name:, canonical_url:, detail_url:, primary_address:, locality: }
  end

  delegate :id, to: :object

  def name
    object.name.presence || primary_address&.fetch(:street_address) || "Building #{id}"
  end

  def canonical_url
    @canonical_url ||= routes.building_url(object, **canonical_url_options)
  end

  def detail_url
    routes.api_v1_building_url(object, **canonical_url_options)
  end

  def primary_address
    serialize_address(primary_address_record) if primary_address_record
  end

  def locality
    place = object.locality
    { id: place.id, name: place.name } if place
  end

  private

  def routes
    Rails.application.routes.url_helpers
  end

  def canonical_url_options
    @canonical_url_options ||= @url_options.merge(People::PublicUrlOptions.call)
  end

  def addresses
    @addresses ||= object.addresses.sort_by(&:id)
  end

  def primary_address_record
    return @primary_address_record if defined?(@primary_address_record)

    @primary_address_record = addresses.find(&:is_primary?) || addresses.first
  end

  def serialize_address(address)
    {
      street_address: address.address(place: nil).squish.presence,
      place: address.city.presence,
      postal_code: address.postal_code.presence,
      as_of_year: address.year,
    }
  end
end
