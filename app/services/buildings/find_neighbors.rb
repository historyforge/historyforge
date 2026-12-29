# frozen_string_literal: true

module Buildings
  # Authorized neighbors for the Building detail map and Forge's Nearby tab.
  class FindNeighbors
    MARKER_FIELDS = %i[id name lat lon year_earliest year_latest building_types_mask distance].freeze
    FORGE_ADDRESS_FIELDS = %i[id building_id is_primary house_number prefix name suffix city].freeze

    # Geocoder::Sql.full_distance coerces its inputs to floats and inlines
    # them. Keep its operation order and numeric subtraction with bound centers.
    DISTANCE_SELECT = <<~SQL.squish.freeze
      $9::numeric * 2 * ASIN(SQRT(
        POWER(SIN(($1::numeric - buildings.lat) * PI() / 180 / 2), 2) +
        COS($1::numeric * PI() / 180) * COS(buildings.lat * PI() / 180) *
        POWER(SIN(($2::numeric - buildings.lon) * PI() / 180 / 2), 2)
      )) AS distance
    SQL

    # @param building [Building] The authorized center of the search.
    # @param ability [Ability] The viewer's permissions, applied before ranking.
    def initialize(building:, ability:)
      @building = building
      @ability = ability
    end

    # @return [Array<Building>] Up to five read-only map markers with distance
    #   and complete addresses for the dated links on the detail page.
    def for_detail_page
      neighbors(fields: MARKER_FIELDS, limit: 5)
    end

    # @return [Array<Building>] Up to eight read-only IDs with the address
    #   fields needed by Building#primary_street_address, including alternate
    #   addresses so the model retains control of primary address selection.
    def for_forge
      neighbors(fields: [:id], limit: 8, address_scope: Address.select(*FORGE_ADDRESS_FIELDS).readonly)
    end

    private

    # Both views omit neighbors for centers without latitude and break ties by ID.
    def neighbors(fields:, limit:, address_scope: nil)
      return [] unless @building.lat?

      rows = Building.find_by_sql(sql(fields, limit), binds, preparable: true)
      rows.each(&:readonly!)
      ActiveRecord::Associations::Preloader.new(records: rows, associations: :addresses, scope: address_scope).call
      rows
    end

    # A candidate beyond the radius cannot displace one inside it. Limiting
    # first avoids repeating the distance expression in the candidate scan.
    def sql(fields, limit)
      nearest = Building.accessible_by(@ability)
                        .select(*(fields - [:distance]), DISTANCE_SELECT)
                        .where('buildings.lat BETWEEN $3 AND $4 AND buildings.lon BETWEEN $5 AND $6')
                        .where('buildings.id != $7')
                        .order(:distance, :id).limit(limit)
      <<~SQL
        SELECT #{fields.join(', ')} FROM (#{nearest.to_sql}) nearest
        WHERE distance BETWEEN 0 AND $8
        ORDER BY distance, id
      SQL
    end

    def binds
      lat, lon = Geocoder::Calculations.extract_coordinates(@building)
      radius = Building::NEARBY_DISTANCE
      south, west, north, east = Geocoder::Calculations.bounding_box([lat, lon], radius)
      # Preserve Geocoder's decimal literals, including bounds more precise
      # than the stored coordinates. PostgreSQL infers each parameter's type.
      values = [lat, lon, south, north, west, east, @building.id, radius, Geocoder::Calculations.earth_radius]
      values.map do |value|
        ActiveRecord::Relation::QueryAttribute.new('neighbor', value.to_s, ActiveRecord::Type::String.new)
      end
    end
  end
end
