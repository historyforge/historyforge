# frozen_string_literal: true

module MediaHelper
  # @param buildings [Enumerable<Building>] Links already scoped for the reader.
  def media_building_links(buildings)
    safe_join(MediaDisplay.buildings(buildings).map { |building| link_to(building.street_address, building) }, tag.br)
  end

  # @param people [Enumerable<Person>] Links already scoped for the reader.
  def media_person_links(people)
    safe_join(MediaDisplay.people(people).map { |person| link_to(person.name, person) }, tag.br)
  end
end
