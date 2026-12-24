# frozen_string_literal: true

class BuildingFromAddress
  # @param record [CensusRecord] The row supplying the original address.
  # @param latitude [Numeric, String, nil] Optional supplied coordinates for a new building.
  # @param longitude [Numeric, String, nil] Optional supplied coordinates for a new building.
  def initialize(record, latitude: nil, longitude: nil)
    @record = record
    @latitude = latitude
    @longitude = longitude
  end

  attr_reader :record

  # @return [Building, nil] The matching or new building if the address can be resolved.
  # @raise [ArgumentError] An explicitly supplied coordinate for a new building is invalid.
  def perform
    return if record.street_house_number.blank? || record.street_name.blank?
    return unless original_address
    return original_address.building if original_address.persisted?
    return unless modern_address
    return modern_address.building if modern_address.persisted?

    building = Building.new locality: record.locality,
                            lat: import_coordinate(@latitude, :latitude, -90..90),
                            lon: import_coordinate(@longitude, :longitude, -180..180),
                            building_type_ids: [3] # residence

    modern_address.is_primary = true
    building.addresses << modern_address
    building.addresses << original_address unless original_address.address == modern_address.address
    raise(building.errors.inspect) unless building.save

    building
  end

  private

  # Validate before Active Record coerces malformed strings into numeric values.
  # @raise [ArgumentError] A supplied value is nonnumeric, nonfinite, or outside its axis range.
  def import_coordinate(value, axis, range)
    return if value.blank?

    coordinate = BigDecimal(value.to_s, exception: false)
    unless coordinate&.finite? && range.cover?(coordinate)
      raise ArgumentError, "Invalid import #{axis} #{value.inspect}. Expected a number in #{range}."
    end
    coordinate
  end

  def original_address
    return @original_address if defined?(@original_address)

    @original_address = find_or_build_address(record.city,
                                              house_number: record.street_house_number,
                                              prefix: record.street_prefix,
                                              name: record.street_name,
                                              suffix: record.street_suffix)
  end

  def modern_address
    return @modern_address if defined?(@modern_address)

    base = ConvertibleAddress.new(record).modernize
    @modern_address = find_or_build_address(base.city,
                                            house_number: base.house_number,
                                            name: base.street_name,
                                            prefix: base.street_prefix,
                                            suffix: base.street_suffix)
  end

  def find_or_build_address(place, **street)
    if record.locality_id
      matches = Address.joins(:building).where(buildings: { locality_id: record.locality_id }).where(street)
      if place.present?
        exact_matches = matches.where(city: place)
        matches = exact_matches if exact_matches.exists?
      end

      building_ids = matches.distinct.limit(2).pluck(:building_id)
      return if building_ids.size > 1
      return matches.first if building_ids.one?
    end

    Address.new(**street, city: place)
  end
end
