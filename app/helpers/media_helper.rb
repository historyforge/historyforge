# frozen_string_literal: true

module MediaHelper
  # @param buildings [Enumerable<Building>] Linked buildings, with addresses preloaded on media pages.
  # @return [Array<Building>] Buildings the reader can open, ordered for display.
  def readable_media_buildings(buildings)
    MediaDisplay.buildings(buildings.select { |building| can?(:read, building) })
  end

  # @param buildings [Enumerable<Building>] Buildings linked to the media record.
  def media_building_links(buildings)
    safe_join(readable_media_buildings(buildings).map { |building| link_to(building.street_address, building) }, tag.br)
  end

  # @param people [Enumerable<Person>] Links already scoped for the reader.
  def media_person_links(people)
    safe_join(MediaDisplay.people(people).map { |person| link_to(person.name, person) }, tag.br)
  end
end
