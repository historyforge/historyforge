# frozen_string_literal: true

module CensusSummaries
  class YearNavigation
    LOCALITY_PREDICATES = %w[locality_id_in locality_id_not_in].freeze
    SHEET_FIELDS = %w[page_number page_side line_number ward enum_dist dwelling_number family_id].freeze
    SHEET_PREDICATE = /\A(?:#{SHEET_FIELDS.join('|')})_/

    # @return [Hash{Integer => Hash, nil}] Links for years supporting the primary field.
    #   The current year has a nil destination.
    attr_reader :destinations

    def initialize(report, available_years, &creator_search_scope)
      @report = report
      @available_years = available_years
      @creator_search_scope = creator_search_scope
      @current_filters = report.search_params.fetch(:s, {})
      @locality_filters = transferable_locality_filters
      @year_specific_filters = @current_filters.except(*LOCALITY_PREDICATES).reject do |predicate, _|
        SHEET_PREDICATE.match?(predicate.to_s)
      end
      @link_params = report.link_params
      @destinations = available_years.filter_map do |year|
        next [year, nil] if year == report.year

        definition = CensusRegistry.for_jurisdiction(report.definition.jurisdiction, year)
        next if report.field && !definition.form_fields.summary_fields.include?(report.field.to_sym)

        [year, summary_year_params(definition)]
      end.to_h
    end

    def other_years_available?
      @available_years.any? { |year| year != @report.year }
    end

    private

    def summary_year_params(definition)
      filters = @locality_filters.merge(transferable_summary_filters(definition.form_fields))
      if @creator_search_scope.call(definition.model)
        filters.merge!(@current_filters.slice(*CreatorFilter::PARAM_KEYS))
      end
      @report.search_params.except(:s, :summary_rows).merge(
        jurisdiction: definition.jurisdiction, year: definition.year, s: filters.presence, facet: @report.field, order: @link_params[:order],
        split_by: @report.split_field, chart_mode: @link_params[:chart_mode],
        omitted_filters: (@current_filters.size - filters.size + @report.search.summary_rows.size).nonzero?
      ).compact
    end

    # Locality choices are site-wide, so validate them once for all destinations.
    def transferable_locality_filters
      locality_ids = @report.site_localities.map { |locality| locality.id.to_s }
      @current_filters.slice(*LOCALITY_PREDICATES).select do |_, values|
        values.present? && (Array(values).map(&:to_s) - locality_ids).empty?
      end
    end

    # Coded filters carry across only when all selected codes exist in the target census.
    def transferable_summary_filters(config)
      return {} if @year_specific_filters.empty?

      fields = CensusFiltersGenerator.generate(Jbuilder.new, config).attributes!
      fields.except('locality_id', *SHEET_FIELDS)
            .each_value
            .each_with_object({}) do |field, filters|
        field.fetch('scopes', {}).each_key do |predicate|
          value = @year_specific_filters[predicate]
          next if value.blank?

          choices = field['choices']
          allowed_values = choices&.map { |choice| Array(choice).last.to_s }
          filters[predicate] = value if !allowed_values || (Array(value).map(&:to_s) - allowed_values).empty?
        end
      end
    end
  end
end
