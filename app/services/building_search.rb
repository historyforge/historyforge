# frozen_string_literal: true

class BuildingSearch < SearchQueryBuilder
  NEARBY_LIMIT = 5

  attr_reader :num_residents, :near, :building_params
  attr_accessor :people, :expanded

  def self.generate(params: {}, user: nil, creator_scope: nil, census_search: nil, list_ability: nil)
    new(
      user:,
      creator_scope:,
      census_search:,
      list_ability:,
      building_params: params[:buildingParams] && parse_params(params[:buildingParams]),
      scope: params[:scope] && params[:scope] != 'on' && params[:scope].to_sym,
      **params.slice(:s, :f, :g, :from, :to, :sort, :people, :near)
    )
  end

  def self.parse_params(params)
    return if params.blank?

    parsed_params = SearchQueryBuilder.parse_filters(params)
    parsed_params.each_with_object({}) do |(key, value), filters|
      next if value.blank?

      filters[key.to_sym] = value.is_a?(Hash) ? value.values : value
    end
  end

  # @return [Array<Building>] Records in search order for the grid and CSV export.
  def results
    scoped.to_a
  end

  memoize :results

  def scoped
    active? && builder.left_outer_joins(:addresses)

    if @list_ability
      builder.merge(Building.accessible_by(@list_ability))
      # Multiple matching address rows must count as one building before pagination.
      builder.group('buildings.id')
    elsif navigation
      builder.merge(Building.accessible_by(Ability.new(user)))
    elsif !user
      builder.reviewed
    end
    builder.without_residents if unpeopled?
    builder.where(reviewed_at: nil) if unreviewed?
    builder.where(investigate: true) if uninvestigated?
    if Current.locality_id && !s.key?('locality_id_in') && !@census_search&.s&.key?('locality_id_in')
      builder.where(locality_id: Current.locality_id)
    end

    if from
      builder.offset(from) if from.positive?
      builder.limit(to - from) unless near
    end

    prepare_expanded_search if expanded
    enrich_with_residents if people.present?
    filter_by_distance if near

    builder.scoped
  end

  memoize :scoped

  # @return [Integer] The grid's result count, including the limit on nearby searches.
  def total_records
    return super unless near || @list_ability

    # Count grouped buildings and distance projections as rows, preserving the nearby limit.
    Building.unscoped.from(scoped, :matching_buildings).count
  end

  # Finds neighbors in the filtered grid, keeping the first row per building.
  # @param record_id [Integer] The current building's ID.
  # @return [Hash, nil] Adjacent building IDs with wraparound, or nil when the building is outside the results.
  def adjacent_record_ids(record_id)
    return nearby_neighbors(record_id) if near

    @navigation = true
    # Address joins can repeat a building. The neighbor query deduplicates the
    # narrow projection instead of grouping the building and address rows.
    relation = scoped.except(:group, :limit, :offset)
    sorts_by_address = building_sort_columns.any? { |column, _| column == 'street_address' }
    relation = relation.distinct unless sorts_by_address
    SearchNavigationNeighbors.new(relation, deduplicate: sorts_by_address).call(record_id)
  end

  def active?
    keys = ransack_params.keys
    creator_filter&.active? || (keys.any? && keys != [:lat_not_null])
  end

  def default_fields
    %w[street_address locality building_type]
  end

  def all_fields
    %w[street_address city locality
       address_house_number
       address_prefix
       address_street_name
       address_suffix
       year_earliest year_latest
       description annotations stories block_number
       building_type lining frame
       architects notes latitude longitude name
       historical_addresses
    ]
  end

  def unreviewed?
    @scope == :unreviewed
  end

  def uninvestigated?
    @scope == :uninvestigated
  end

  def unpeopled?
    @scope == :unpeopled
  end

  private

  # Geocoder orders by a distance alias in its projection. Keep that projection
  # in the limited query and read the IDs from the outer query.
  # @return [Hash, nil] Wrapped neighbors among the first five rows after deduplication.
  def nearby_neighbors(record_id)
    return unless record_id

    @navigation = true
    nearby = scoped.except(:offset).limit(NEARBY_LIMIT)
    navigation_id = Building.arel_table[:id].as('navigation_id')
    sql = "SELECT navigation_id FROM (#{nearby.select(navigation_id).to_sql}) AS nearby_buildings"
    ordered_ids = Building.with_connection do |connection|
      connection.select_values(sql, 'Nearby building navigation')
    end.uniq

    index = ordered_ids.index(record_id)
    return unless index

    {
      previous_id: ordered_ids.fetch(index - 1),
      next_id: ordered_ids.fetch((index + 1) % ordered_ids.length),
    }
  end

  def filter_column(field)
    {
      'locality_id' => 'locality',
      'building_types_id' => 'building_type',
      'street_name' => 'address_street_name',
      'lining_type_id' => 'lining',
      'frame_type_id' => 'frame',
      'architects_id' => 'architects'
    }.fetch(field, field)
  end

  def filter_by_distance
    coordinates = near.split('+').map(&:to_d)
    builder.near(coordinates)
    # A grid block can only slice the first five results in distance order.
    limit = @list_ability && from ? [[to, NEARBY_LIMIT].min - from, 0].max : NEARBY_LIMIT
    builder.limit(limit)
  end

  def prepare_expanded_search
    unless navigation
      builder.preload(:locality) if f.include?('locality')
      builder.preload(:addresses) if f.intersect?(%w[street_address address_street_name historical_addresses])
      builder.preload(:architects) if f.include?('architects')
      builder.preload(:rich_text_description) if f.include?('description')
    end
    add_order_clause
  end

  def entity_class
    Building
  end

  def enrich_with_residents
    return builder.none unless @census_search

    people_records = @census_search.scoped.except(:order, :includes)
    people_records = people_records.accessible_by(Ability.new(user))
    people_records = people_records.reviewed unless @census_search.unreviewed?
    return builder.where(id: people_records.select(:building_id)) if navigation && !near

    building_ids = people_records.pluck(:building_id)

    @num_residents = building_ids.size
    builder.where(id: building_ids)
  end

  def add_order_clause
    building_sort_columns.each do |column, direction|
      if column == 'street_address'
        builder.order_by_street_address(direction)
      else
        builder.order(Building.table_name => { column => direction })
      end
    end
    builder.order(Building.table_name => { id: :asc }) unless near
  end

  def building_sort_columns
    columns = sort_columns.select { |column, _| column == 'street_address' || Building.column_names.include?(column) }
    columns.presence || [['street_address', 'asc']]
  end
end
