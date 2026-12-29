# frozen_string_literal: true

module Buildings
  # Nearby markers shared by the detail map and its address links.
  class DetailPageNeighbors
    FIELDS = %i[id name lat lon year_earliest year_latest building_types_mask].freeze

    # @param building [Building] The geocoded center of the detail map.
    # @param ability [Ability] The viewer's permissions, applied before ranking.
    # @return [Array<Building>] Up to five read-only markers with addresses,
    #   ordered by spherical distance and then ID for coincident or tied markers.
    def self.call(building:, ability:)
      new(building:, ability:).call
    end

    def initialize(building:, ability:)
      @building = building
      @ability = ability
    end

    def call
      rows = Building.find_by_sql(sql, binds, preparable: true)
      rows.each(&:readonly!)
      ActiveRecord::Associations::Preloader.new(records: rows, associations: :addresses).call
      rows
    end

    private

    # A candidate beyond the radius cannot displace one inside it. Limiting
    # first avoids repeating the distance expression in the candidate scan.
    def sql
      nearest = Building.accessible_by(@ability)
                        .select(*FIELDS, "#{distance_sql} AS distance")
                        .where('buildings.lat BETWEEN $3 AND $4 AND buildings.lon BETWEEN $5 AND $6')
                        .where('buildings.id != $7')
                        .order(:distance, :id).limit(5)
      <<~SQL
        SELECT * FROM (#{nearest.to_sql}) nearest
        WHERE distance BETWEEN 0 AND $8
        ORDER BY distance, id
      SQL
    end

    # Geocoder::Sql.full_distance coerces its inputs to floats and inlines
    # them. Keep its operation order and numeric subtraction with bound centers.
    def distance_sql
      <<~SQL.squish
        #{Geocoder::Calculations.earth_radius} * 2 * ASIN(SQRT(
          POWER(SIN(($1::numeric - buildings.lat) * PI() / 180 / 2), 2) +
          COS($1::numeric * PI() / 180) * COS(buildings.lat * PI() / 180) *
          POWER(SIN(($2::numeric - buildings.lon) * PI() / 180 / 2), 2)
        ))
      SQL
    end

    def binds
      lat, lon = Geocoder::Calculations.extract_coordinates(@building)
      radius = Building::NEARBY_DISTANCE
      south, west, north, east = Geocoder::Calculations.bounding_box([lat, lon], radius)
      # Preserve Geocoder's decimal literals, including bounds more precise
      # than the stored coordinates. PostgreSQL infers each parameter's type.
      [lat, lon, south, north, west, east, @building.id, radius].map do |value|
        ActiveRecord::Relation::QueryAttribute.new('neighbor', value.to_s, ActiveRecord::Type::String.new)
      end
    end
  end
end
