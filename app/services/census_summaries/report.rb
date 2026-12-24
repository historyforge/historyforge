# frozen_string_literal: true

module CensusSummaries
  class Report
    class InvalidSelection < StandardError; end

    CHART_MODES = {
      'grouped' => 'Compare counts',
      'stacked' => 'Totals and breakdown',
      'percent' => 'Compare percentages'
    }.freeze
    DEFAULT_CHART_MODE = 'percent'
    MAX_UNPAGED_CROSSTAB_CELLS = 5_000

    attr_reader :definition, :year, :search, :search_params, :field, :localities, :locality_selection,
                :coverage_targets, :coverage_counts, :statistics, :order, :split_field, :split, :chart_mode

    # @return [Array<Locality>] The site's locality choices before report filters.
    attr_reader :site_localities

    def initialize(year: nil, params:, user:, creator_scope:,
                   definition: CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year))
      @definition = definition
      @year = definition.year
      @user = user
      @creator_scope = creator_scope
      @locality_param = params[:summary_locality]
      @order = %w[count_asc count_desc].find { |order| order == params[:order] } || 'value'
      @search_params = params.slice('s', 'scope', 'locality_slug', 'summary_rows')
      @search_params.delete(:scope) unless %w[unhoused unreviewed unmatched].include?(@search_params[:scope])
      @search = build_search
      @site_localities = Locality.all.to_a
      normalize_filters
      @search = build_search if @locality_param.present?
      @field = params[:facet].presence
      @field = 'age' if @field == 'age_months' && age_months_available?
      if @field
        raise InvalidSelection unless search.summary_fields.map(&:to_s).include?(@field)

        @split_field = params[:split_by] if split_fields.map(&:to_s).include?(params[:split_by])
      end
      load_summary_coverage
      build_statistics(params) if @field
      @coverage_counts ||= count_coverage
    end

    def title
      title = "#{year} Census Record Summaries"
      locality_id ? "#{title} for #{localities.first.name}" : title
    end

    def locality_id
      locality_selection if locality_selection.is_a?(Integer)
    end

    def matching_record_columns
      fields = (search.columns + [field, split_field].compact).uniq
      fields |= CensusFacet.new(search, :age).columns.map(&:to_s) if fields.include?('age')
      fields
    end

    # @param row [String, nil] Primary-field row selector, such as `value:Black`.
    # @param group_row [String, nil] Split-field row selector in the same format.
    # @return [Hash] Census List parameters retaining the report's record filters.
    def matching_record_params(row: nil, group_row: nil)
      result = link_params.except(:summary_locality).merge(results: '1').compact
      if row || group_row
        result[:summary_rows] = search.summary_rows.dup
        result[:summary_rows][field] = row if row
        result[:summary_rows][split_field] = group_row if group_row
        result[:f] = matching_record_columns
      end
      result
    end

    def link_params
      path_params = search_params.merge(jurisdiction: @definition.jurisdiction, year:, facet: field)
      path_params[:split_by] = split_field if split_field
      path_params[:chart_mode] = chart_mode if chart_mode && chart_mode != DEFAULT_CHART_MODE
      path_params[:order] = order unless order == 'value'
      if search.s[:locality_id_in].blank? && Current.locality
        path_params[:s] = search_params.fetch(:s, {}).merge(locality_id_in: [Current.locality.id])
      elsif search.s[:locality_id_in].blank?
        path_params[:summary_locality] = 'all'
      end
      path_params
    end

    # @return [Array<Array>] Primary labels and totals, in the selected table order.
    def table_rows
      rows = split ? split.primary_totals.to_a : statistics.fetch(:rows)
      return rows if order == 'value'

      direction = order == 'count_asc' ? 1 : -1
      rows.each_with_index.sort_by { |(_, count), index| [direction * count, index] }.map(&:first)
    end

    # Large cross-tabs follow chart pagination to bound the number of HTML cells.
    def paged_crosstab?
      split.page_count > 1 && split.primary_totals.size * split.groups.size > MAX_UNPAGED_CROSSTAB_CELLS
    end

    def split_fields
      search.summary_fields.excluding(:age_months, field&.to_sym)
    end

    def locality_return_params
      search_params.except(:locality_slug).merge(
        jurisdiction: @definition.jurisdiction, year:, facet: field, split_by: split_field, chart_mode: link_params[:chart_mode], order: link_params[:order],
        s: search_params.fetch(:s, {}).except('locality_id_in').presence
      )
    end

    def review_status
      return 'Reviewed records only' unless @user
      return 'Unreviewed records only' if search.unreviewed?

      'Reviewed and unreviewed records'
    end

    private

    def build_search
      CensusRecordSearch.generate(params: search_params, definition: @definition, user: @user, creator_scope: @creator_scope)
    end

    def age_months_available?
      search.entity_class.column_names.include?('age_months')
    end

    def normalize_filters
      filters = search.s.compact_blank
      if filters[:creation_date_range] == 'all'
        filters = filters.except(:creation_date_range, :creation_date_from, :creation_date_to)
      end
      if @locality_param.present?
        ids = @site_localities.map { |locality| locality.id.to_s }
        raise InvalidSelection unless @locality_param == 'all' || ids.include?(@locality_param)

        filters[:locality_id_in] = @locality_param == 'all' ? ids : [@locality_param]
      end
      search_params[:s] = filters.presence
      search_params[:summary_rows] = search.summary_rows.presence
      search_params.compact!
    end

    def build_statistics(params)
      if split_field
        @chart_mode = params[:chart_mode].presence_in(CHART_MODES.keys) || DEFAULT_CHART_MODE
        @split = Split.new(search, field, split_field, page: params[:chart_page]) do |columns|
          combined_facet_counts(columns)
        end
        @statistics = split.statistics
      else
        facet = CensusFacet.new(search, field)
        counts = combined_facet_counts(facet.columns)
        @statistics = counts ? facet.calculate(counts) : facet.calculate
      end
    end

    # A single-table query can count both the filtered facet and full locality coverage.
    def combined_facet_counts(columns)
      result = CoverageAggregation.new(search, coverage_targets.keys).call(columns)
      return unless result

      counts, @coverage_counts = result
      counts
    end

    def load_summary_coverage
      locality_ids = search.s[:locality_id_in]
      @localities = if locality_ids
        selected_ids = Array(locality_ids).map(&:to_s)
        @site_localities.select { |locality| selected_ids.include?(locality.id.to_s) }
      elsif Current.locality
        [Current.locality]
      else
        @site_localities
      end
      @locality_selection = if @localities.one? && (locality_ids || Current.locality) && @locality_param != 'all'
        @localities.first.id
      elsif @localities.size == @site_localities.size
        'all'
      end
      @coverage_targets = CensusCoverage.where(census_year: year, locality: @localities).index_by(&:locality_id)
    end

    def count_coverage
      search.entity_class.where(locality_id: coverage_targets.keys).group(:locality_id)
            .pluck(:locality_id, Arel.sql('COUNT(*)'), Arel.sql('COUNT(reviewed_at)'))
            .to_h { |id, total, reviewed| [id, [total, reviewed]] }
    end
  end
end
