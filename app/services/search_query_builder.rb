# frozen_string_literal: true

# The base class for all _search classes.
class SearchQueryBuilder
  extend ActiveModel::Naming
  include ActiveModel::Conversion
  include ActiveModel::Validations
  include FastMemoize

  attr_accessor :page, :s, :f, :g, :user, :c, :d, :sort, :paged, :per, :scope, :from, :to, :navigation

  delegate :any?, :present?, :each, :first, :last,
           :current_page, :total_pages, :limit_value, :count,
           to: :scoped

  validates :t, presence: true

  def initialize(*args)
    options = args.extract_options!
    options&.each do |key, value|
      instance_variable_set :"@#{key}", value if value.present?
    end
    @s ||= {}
    @g ||= {}
    @f = default_fields if @f.blank? || @f.is_a?(String)
    @f = @f.values if @f.is_a?(Hash) # Shouldn't be a hash but somehow possible...
    @from = @from.to_i if @from
    @to = @to.to_i if @to
    ransack_params
    @f |= filter_columns(s).intersection(all_fields) if s.present?
  end

  def active?
    creator_filter&.active? || ransack_params.keys.any?
  end

  def creator_filter
    return unless @creator_scope

    @creator_filter ||= CreatorFilter.new(scope: @creator_scope, params: s)
  end

  def default_field?(field)
    default_fields.include?(field.to_s)
  end

  def columns
    f ? f | ['id'] : []
  end

  memoize :columns

  # Resolves requested CSV columns against the grid's supported readers before
  # an export uses their names for method dispatch.
  # @return [Array<String>] Supported columns in request order, including ID.
  def csv_columns
    columns.intersection(all_fields + ['id'])
  end

  def total_records
    count
  end

  # Finds adjacent IDs in searches that carry their own ordering and result limit.
  # @param current_id [Integer] The current record's ID.
  # @param unique [Boolean] Keep the first occurrence of each ID in result order.
  # @return [Hash, nil] Adjacent IDs with wraparound, or nil when the current record is outside the results.
  def navigation_neighbors(current_id, unique: false)
    return nil unless current_id

    @navigation = true

    # Get the ordered list of IDs from the main query (respects all filters and sorting)
    base_query = scoped
    base_query = base_query.offset(nil).limit(nil) if from || to

    # Ensure the base query includes id in its select list
    base_query = base_query.select("#{entity_class.table_name}.*") unless base_query.select_values.include?("#{entity_class.table_name}.id")

    # A custom projection such as Geocoder's can already include the record ID.
    # Give the navigation column its own name so PostgreSQL can address it.
    navigation_id = entity_class.arel_table[:id].as('navigation_id')
    sql = "SELECT navigation_id FROM (#{base_query.select(navigation_id).to_sql}) AS subquery"
    ordered_ids = entity_class.with_connection { |connection| connection.select_values(sql, 'Limited search navigation') }
    ordered_ids.uniq! if unique

    # Find the current position in the ordered list
    current_index = ordered_ids.index(current_id)
    return nil unless current_index

    last_index = ordered_ids.length - 1
    {
      previous_id: ordered_ids.fetch(current_index.zero? ? last_index : current_index - 1),
      next_id: ordered_ids.fetch(current_index == last_index ? 0 : current_index + 1),
    }
  end

  class Builder
    def initialize(relation)
      @scoped = relation
    end

    attr_reader :scoped

    def method_missing(method, *)
      if @scoped
        @scoped = @scoped.public_send(method, *)
      else
        super
      end
    end

    def respond_to_missing?(method_name, include_private = false)
      @scoped.send :respond_to_missing?, method_name, include_private
    end
  end

  private

  def filter_columns(filters)
    filters.flat_map do |key, value|
      if key.to_s == 'g'
        value.values.flat_map { |group| filter_columns(group) }
      else
        predicate = Ransack::Predicate.detect_from_string(key.to_s)
        filter_column(key.to_s.delete_suffix("_#{predicate}")) if predicate
      end
    end.compact
  end

  def filter_column(field)
    field
  end

  def sort_columns
    return [] unless sort.is_a?(Hash)

    sort.values.filter_map do |entry|
      next unless entry.is_a?(Hash)

      column, direction = entry.with_indifferent_access.values_at(:colId, :sort)
      direction = direction.to_s.downcase
      [column, direction] if column.is_a?(String) && %w[asc desc].include?(direction)
    end
  end

  def builder
    relation = entity_class.ransack(ransack_params).result
    relation = creator_filter.apply(relation) if creator_filter
    Builder.new(relation)
  end

  memoize :builder

  def ransack_params
    prepare_search_filters
    build_ransack_params(s)
  end

  def build_ransack_params(filters)
    params = {}
    filters.each do |key, value|
      next if CreatorFilter::PARAM_KEYS.include?(key.to_sym)

      if key.to_s == 'g'
        params[:g] ||= []
        params[:g].concat(value.values.map { |group| build_ransack_params(group) })
        next
      end

      if !value.is_a?(Array) || !value.include?("blank") || !key.to_s.end_with?("_in")
        params[key.to_sym] = value
        next
      end

      excluding = key.to_s.end_with?("_not_in")
      blank_key = key.to_s.sub(/(?:not_)?in\z/, excluding ? "present" : "blank").to_sym
      choices = value - ["blank"]
      if choices.empty?
        params[blank_key] = true
      else
        params[:g] ||= []
        params[:g] << { m: excluding ? "and" : "or", key.to_sym => choices, blank_key => true }
      end
    end
    params
  end

  memoize :ransack_params

  class InvalidFilters < ArgumentError; end

  def self.parse_filters(value)
    value = JSON.parse(value) if value.is_a?(String)
    value = value.to_unsafe_hash if value.respond_to?(:to_unsafe_hash)
    raise InvalidFilters unless value.is_a?(Hash)

    value
  rescue JSON::ParserError
    raise InvalidFilters
  end

  def prepare_search_filters
    @s = SearchQueryBuilder.parse_filters(@s)
    @s = @s.reject { |key, value| value == "" || (!@creator_scope && CreatorFilter::PARAM_KEYS.include?(key.to_sym)) }
    @s.each do |key, value|
      @s[key] = key.to_s == 'g' ? normalize_groups(value) : normalize_filter_value(value)
    end
  end

  def normalize_filter_value(value)
    case value
    when String
      value.squish
    when Array, Hash
      (value.is_a?(Hash) ? value.values : value).map { |item| item.is_a?(String) ? item.squish : item }
    else
      value
    end
  end

  def normalize_groups(groups, depth: 1, scopes: entity_class.ransackable_scopes.map(&:to_s))
    raise InvalidFilters unless depth <= 10 && (groups.is_a?(Hash) || groups.is_a?(Array))

    groups = groups.values if groups.is_a?(Hash)
    groups.each_with_index.to_h do |group, index|
      raise InvalidFilters unless group.is_a?(Hash)

      normalized = group.each_with_object({}) do |(key, value), fields|
        key = key.to_s
        fields[key] = case key
                      when 'g'
                        normalize_groups(value, depth: depth + 1, scopes:)
                      when 'm'
                        raise InvalidFilters unless %w[and or].include?(value)

                        value
                      else
                        raise InvalidFilters if scopes.include?(key) || !Ransack::Predicate.detect_from_string(key)

                        normalize_filter_value(value)
                      end
      end
      # Explicit indexes keep sibling groups distinct in Rails query strings.
      [index.to_s, normalized]
    end
  end
end
