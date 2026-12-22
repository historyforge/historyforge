# frozen_string_literal: true

module Buildings
  # Formats selected Buildings search columns for grid rows and CSV export.
  class SearchFields
    def initialize(building)
      @building = building
      @details = DetailFields.new(building)
    end

    # @param columns [Array<String>] The supported export columns in header order.
    # @return [Array] Values in the same order, including blank cells.
    def self.values(building, columns)
      fields = new(building)
      columns.map { |column| fields.value(column) }
    end

    # @param column [String] A supported Buildings search column.
    # @return [Object, nil] The value before grid-specific truncation.
    def value(column)
      case column
      when 'street_address', 'name', 'year_earliest', 'year_latest', 'stories', 'building_type', 'lining', 'frame', 'architects'
        @details.public_send(column)
      when 'id', 'city', 'address_house_number', 'address_street_name', 'annotations', 'block_number', 'notes', 'latitude', 'longitude'
        @building.public_send(column)
      when 'address_prefix'
        @building.address_street_prefix
      when 'address_suffix'
        @building.address_street_suffix
      when 'locality'
        @building.locality&.name || 'None'
      when 'description'
        @building.description&.body
      when 'historical_addresses'
        @building.addresses.reject(&:is_primary).map(&:address).join(', ')
      end
    end
  end
end
