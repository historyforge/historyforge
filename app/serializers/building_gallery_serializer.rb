# frozen_string_literal: true

# Supplies photographs and their building context to the Forge panel and gallery.
class BuildingGallerySerializer < ApplicationSerializer
  # @param building [Building] The authorized building.
  # @param photos [Enumerable<Photograph>] Readable photographs with an attached image, in display order.
  # @param nearby [Enumerable<Building>] Readable nearby buildings.
  # @param ability [Ability] Used for the kiosk's edit permission flags.
  # @param routes [ActionController::Base] The request's routing context for record and image URLs.
  def initialize(building, photos:, nearby:, ability:, routes:)
    super(building)
    @photos = photos
    @nearby = nearby
    @ability = ability
    @routes = routes
  end

  # @return [Hash] Place details, rendered Action Text or nil, nearby places, and gallery images.
  def serializable_hash
    {
      id: object.id,
      address: object.primary_street_address,
      url: @routes.building_path(object),
      can_edit: @ability.can?(:update, object),
      description_html: object.description.presence&.to_s,
      nearby: @nearby.map { |building| { id: building.id, address: building.primary_street_address } },
      photos: @photos.map { |photo| photograph(photo) },
    }
  end

  private

  # @return [Hash] Gallery metadata and the full record URL scoped to the selected building.
  def photograph(photo)
    {
      id: photo.id,
      caption: photo.caption,
      date: photo.date_text,
      description: photo.description,
      creator: photo.creator,
      url: @routes.building_photograph_path(object, photo),
      can_edit: @ability.can?(:update, photo),
      thumbnail: @routes.url_for(photo.file.variant(resize_to_limit: [320, 240])),
      image: @routes.url_for(photo.file.variant(resize_to_limit: [1600, 1200])),
    }
  end
end
