# frozen_string_literal: true

class BuildingSearch < SearchQueryBuilder
  attr_reader :num_residents, :near, :building_params
  attr_accessor :people, :expanded

  def self.generate(params: {}, user: nil, creator_scope: nil, census_search: nil)
    new(
      user:,
      creator_scope:,
      census_search:,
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

  def results
    results = scoped.to_a
    if @residents
      results.each do |result|
        result.residents = @residents[result.id]
      end
    end

    results.map(&:decorate)
  end

  memoize :results

  def scoped
    active? && builder.left_outer_joins(:addresses)

    if navigation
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
      builder.limit(to - from)
    end

    prepare_expanded_search if expanded
    enrich_with_residents if people.present?
    filter_by_distance if near

    builder.scoped
  end

  memoize :scoped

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
    builder.limit(5)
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
    building_ids = people_records.pluck(:building_id)

    @num_residents = building_ids.size
    builder.where(id: building_ids)
  end

  def add_order_clause
    columns = sort_columns.select { |column, _| column == 'street_address' || Building.column_names.include?(column) }
    columns = [['street_address', 'asc']] if columns.empty?
    columns.each do |column, direction|
      if column == 'street_address'
        builder.order_by_street_address(direction)
      else
        builder.order(Building.table_name => { column => direction })
      end
    end
    builder.order(Building.table_name => { id: :asc }) unless near
  end
end
