# frozen_string_literal: true

module Buildings
  # Formats the building values shared by the HTML detail and the Forge JSON.
  class DetailFields
    # @param building [Building] The model supplying persisted building values.
    def initialize(building)
      @building = building
    end

    def name = @building.name || @building.street_address

    def street_address = @building.primary_street_address

    # @return [Array<Address>] Addresses ordered by their effective year.
    def addresses = @building.addresses.sort

    # @param address [Address] One current or historical address of this building.
    # @return [String] The street and full Locality, inserting Place only when
    #   it differs from both names used for the Locality. Without a Locality,
    #   show the recorded address including its Place.
    def address_with_locality(address)
      locality = @building.locality
      return address.address.squish unless locality

      place = address.city&.squish
      if place.present? && [locality.name, locality.short_name].none? { |name| name.squish.casecmp?(place) }
        [address.address(place: nil).squish, place, locality.name].compact_blank.join(', ')
      else
        address.address(place: locality.name).squish
      end
    end

    def building_type
      @building.building_types.map { |type| type.name.capitalize }.join('/')
    end

    def year_earliest = year_phrase(@building.year_earliest, @building.year_earliest_circa)

    def year_latest = year_phrase(@building.year_latest, @building.year_latest_circa)

    # @return [String] Full names sorted as in the building summary, or an empty string if uncredited.
    def architects = @building.architects.map(&:name).sort.join(', ')

    def lining = @building.lining_type&.name&.capitalize

    def frame = @building.frame_type&.name&.capitalize

    # @return [Integer, Float, nil] Whole stories render without a decimal.
    def stories
      stories = @building.stories
      return if stories.blank?

      (stories % 1).zero? ? stories.to_i : stories
    end

    private

    def year_phrase(year, circa)
      return (circa ? 'Unknown' : '') if year.blank?
      return "#{year} (ca.)" if circa

      year
    end
  end
end
