# frozen_string_literal: true

# Builds the Census search relation from the grid's filters, sort, and pagination.
class CensusRecordSearch < SearchQueryBuilder
  PAGE_NUMBER_MAX = 10_000
  QUICK_FILTERS = { unhoused: 'No Building', unreviewed: 'Not Reviewed', unmatched: 'No Person' }.freeze

  attr_accessor :page, :s, :f, :g, :user, :sort, :from, :to, :scope, :entity_class, :form_fields_config

  private def ransack_params
    entity_class.race_filter_params(super)
  end

  SUMMARY_ROW_LABELS = {
    'blank' => 'Blank', 'unknown' => 'Unknown', 'outside_range' => 'Outside the chart range'
  }.freeze

  def summary_rows
    @summary_rows ||= if @requested_summary_rows.is_a?(Hash)
      @requested_summary_rows.stringify_keys.slice(*summary_fields.map(&:to_s)).select do |_field, row|
        row.is_a?(String) && (row.start_with?('value:') || SUMMARY_ROW_LABELS.key?(row))
      end
    else
      {}
    end
  end

  def summary_row_label(row)
    SUMMARY_ROW_LABELS.fetch(row) { row.delete_prefix('value:') }
  end

  def active?
    super || summary_rows.present?
  end

  def census_scope_search?
    (@s[:enum_dist_eq].present? || entity_class.year < 1880) && @s[:page_number_eq].present? && ([1850, 1860, 1870, 1950].include?(entity_class.year) || @s[:page_side_eq].present?)
  end

  # @return [Enumerator::Lazy] Census rows in search order.
  def results
    scoped.lazy
  end

  memoize :results

  # @return [ActiveRecord::Relation] Readable rows matching the search and requested range.
  def scoped
    builder.includes(:locality) if f.include?('locality_id') && !navigation
    builder.where(locality_id: Current.locality_id) if Current.locality_id && !s.key?('locality_id_in')

    builder.merge(readable_records)

    builder.offset(from) if from&.positive?
    builder.limit(to - from) if from && to

    add_scopes
    add_sorts

    summary_rows.reduce(builder.scoped) do |relation, (field, row)|
      CensusFacet.new(self, field).matching_records(relation, row)
    end
  end

  memoize :scoped

  # Only the unrestricted default order matches the page index. Restored
  # criteria and the selected locality apply even to a bare navigation URL.
  # @param neighbor_key [:previous_id, :next_id] Direction in the ordered grid.
  # @return [Integer, nil] Adjacent readable ID with wraparound, or nil outside the search.
  def adjacent_record_id(record_id, neighbor_key)
    return super if active? || scope.present? || Current.locality_id

    ordering = sort_columns
    return super unless ordering.empty? || ordering == [['census_scope', 'asc']]

    CensusRecords::PageNeighbor.new(readable_records, census_page_sort_expressions).call(record_id, neighbor_key)
  end

  # Finds the neighbors in the full filtered grid, without the grid's pagination.
  # @param record_id [Integer] The current record's primary key.
  # @return [Hash, nil] Previous and next IDs with wraparound, or nil when the record is outside the results.
  def adjacent_record_ids(record_id)
    @navigation = true
    SearchNavigationNeighbors.new(scoped.except(:limit, :offset)).call(record_id)
  end

  def add_scopes
    builder.includes(:building) if (f.include?('latitude') || f.include?('longitude')) && !navigation
    builder.unhoused if unhoused?
    builder.unreviewed if unreviewed?
    builder.unmatched if unmatched?
  end

  def add_sorts
    orders = sort_columns.flat_map { |column, direction| orders_for(column, direction) }
    orders = orders_for('census_scope', 'asc') if orders.empty?
    builder.order(*orders, entity_class.arel_table[:id].asc.nulls_last)
  end

  # @param year [Integer, String] The legacy federal year used by saved searches and routes.
  # @param definition [CensusDefinition] The exact schedule for a jurisdiction-aware route.
  # @param user [User, nil] The viewer whose census read permissions are applied.
  # @return [CensusRecordSearch] Search configured with the registered model and fields.
  def self.generate(year: nil, definition: CensusRecord.for_year(year).census_definition, params: {}, user:, creator_scope: nil)
    scope = params[:scope]
    new entity_class: definition.model,
        form_fields_config: definition.form_fields,
        user: user,
        creator_scope:,
        s: params[:s],
        f: params[:f],
        g: params[:g],
        requested_summary_rows: params[:summary_rows],
        sort: params[:sort],
        scope: scope && scope != 'on' ? scope.to_sym : nil,
        from: params[:from]&.to_i,
        to: params[:to]&.to_i
  end

  def default_fields
    %w[census_scope street_address name].tap do |fields|
      fields << 'relation_to_head' if entity_class.year >= 1880
    end.tap do |fields|
      fields.concat(%w[sex race age pob occupation])
    end
  end

  def max_page_number
    selected = s[:page_number_eq].to_i
    query = readable_records
    query = query.where(locality_id: Current.locality_id) if Current.locality_id
    [query.maximum(:page_number).to_i, selected].max
  end

  def all_fields
    CensusFieldListGenerator.new(form_fields_config).render
  end

  def unhoused?
    @scope == :unhoused
  end

  def unreviewed?
    @scope == :unreviewed
  end

  def unmatched?
    @scope == :unmatched
  end

  def summary_fields
    form_fields_config.summary_fields
  end

  def refinement_counts
    relation = scoped.except(:select, :order, :limit, :offset, :includes)
    %i[pob occupation race].filter_map do |field|
      next unless entity_class.column_names.include?(field.to_s)

      column = entity_class.arel_table[field]
      # Text equality in search ignores case, so count case variants together.
      group = field == :race ? column : Arel::Nodes::NamedFunction.new('LOWER', [column])
      count = Arel.star.count
      values = relation.where.not(field => [nil, '']).group(group)
                       .order(count.desc, group.asc).limit(4)
                       .pluck(column.minimum, count)
      { field:, label: Translator.filter(entity_class, field), values: }
    end
  end

  def query_values(field, term)
    return [] unless entity_class.column_names.include?(field) && term.length <= 100
    return [] unless form_fields_config.search_value_lookup?(field.to_sym)

    column = entity_class.arel_table[field]
    normalized = Arel::Nodes::NamedFunction.new('LOWER', [column])
    pattern = "%#{entity_class.sanitize_sql_like(term.downcase)}%"
    scoped.except(:select, :order, :limit, :offset, :includes)
          .where.not(field => [nil, ''])
          .where(normalized.matches(pattern))
          .group(normalized).order(Arel.star.count.desc, normalized.asc).limit(8)
          .pluck(column.minimum)
  end

  private

  # @return [ActiveRecord::Relation] Rows permitted by the same policy as census detail pages.
  def readable_records
    entity_class.accessible_by(Ability.new(user), :read)
  end

  # Both the grid and neighbor query use these terms. PostgreSQL defaults to
  # NULLS LAST for ASC and NULLS FIRST for DESC. Middle names always sort NULLS FIRST.
  def orders_for(column, direction)
    sort_expressions(column).map do |expression|
      order = expression.public_send(direction)
      nulls_first = direction == 'desc' || (column == 'name' && expression == entity_class.arel_table[:middle_name])
      nulls_first ? order.nulls_first : order.nulls_last
    end
  end

  def sort_expressions(column)
    table = entity_class.arel_table
    case column
    when 'name'
      [Arel.sql('lower(last_name)'), Arel.sql('lower(first_name)'), table[:middle_name]]
    when 'street_address'
      street = %i[street_name street_prefix street_suffix].map { |field| table[field] }
      [*street, Arel.sql("substring(street_house_number, '^[0-9]+')::int")]
    when 'census_scope'
      census_page_sort_expressions
    when 'family_id'
      [numeric_sort_expression(column)]
    else
      column_sort_expressions(column)
    end
  end

  # Shared by grid sorting and indexed navigation. District numbers sort
  # numerically first, with the original text distinguishing e.g. 10 and 10A.
  def census_page_sort_expressions
    table = entity_class.arel_table
    page = [table[:page_number], table[:page_side], table[:line_number]]
    return page if entity_class.year < 1880

    [table[:ward], numeric_sort_expression('enum_dist'), table[:enum_dist], *page]
  end

  def column_sort_expressions(column)
    return [] unless entity_class.column_names.include?(column)

    [column.include?('wages') ? numeric_sort_expression(column) : entity_class.arel_table[column]]
  end

  def numeric_sort_expression(column)
    quoted = entity_class.connection.quote_column_name(column)
    Arel.sql("NULLIF(regexp_replace(NULLIF(#{quoted}, ''), '[^0-9]+', '', 'g'), '')::numeric")
  end

  def prepare_search_filters
    super
    normalize_name_filter!
    normalize_page_number_filter!
  end

  def normalize_name_filter!
    # Older HFQL URLs used an equality predicate that Census did not apply.
    legacy_name = @s.delete('name_eq') || @s.delete(:name_eq)
    if legacy_name.present? && @s['name_cont'].blank? && @s[:name_cont].blank?
      @s['name_cont'] = legacy_name
    end
  end

  def normalize_page_number_filter!
    value = @s[:page_number_eq]
    return if value.blank?

    page = value.to_i
    if page.positive? && value.to_s.match?(/\A\d+\z/)
      @s[:page_number_eq] = page.clamp(1, PAGE_NUMBER_MAX).to_s
    else
      @s.delete(:page_number_eq)
    end
  end
end
