# frozen_string_literal: true

require 'csv'

module CensusSummaries
  class CsvExport
    def initialize(report)
      @report = report
    end

    def generate
      statistics = @report.statistics
      locality_names = @report.localities.map(&:name)
      denominator = statistics[:included]
      filters = @report.search_params.fetch(:s, {}).except('locality_id_in')
      filters[:summary_rows] = @report.search.summary_rows if @report.search.summary_rows.present?
      context = [
        @report.year, @report.field, Translator.filter(@report.search.entity_class, @report.field), spreadsheet_text(locality_names.to_sentence),
        @report.search_params[:scope], @report.review_status,
        filters.to_json, statistics[:matching], denominator, statistics[:blank],
        statistics[:unknown], statistics[:outside_range], statistics[:conditional],
        @report.localities.count { |locality| @report.coverage_targets.key?(locality.id) },
        @report.localities.size
      ]

      CSV.generate do |csv|
        headers = %w[census_year field field_label localities search_scope record_access filters_json
                  matching_records included_records blank_records unknown_records outside_chart_range
                  conditional_field localities_with_coverage_targets locality_count]
        values = %w[recorded_value records percent_of_included]
        if @report.split
          write_split(csv, headers, values, context)
        elsif denominator.zero?
          csv << headers + values
          csv << context
        else
          csv << headers + values
          statistics[:rows].each do |label, count|
            csv << [*context, spreadsheet_text(label), count, (count.fdiv(denominator) * 100).round(2)]
          end
        end
      end
    end

    private

    # Preserve the split-category percentage and append the primary-category share
    # used by the chart and cross-tabulation.
    def write_split(csv, headers, values, context)
      csv << headers + %w[split_field split_value group_matching_records group_included_records
                         group_blank_records group_unknown_records group_outside_chart_range
                         split_blank_records split_unknown_records split_outside_chart_range] + values +
             ['percent_of_primary_value']
      split = @report.split
      exclusions = split.excluded.values_at('blank', 'unknown', 'outside_range').map { |count| count || 0 }
      if split.groups.empty?
        csv << [*context, @report.split_field, *Array.new(6), *exclusions]
        return
      end

      split.groups.each do |group|
        group_context = [*context, @report.split_field, spreadsheet_text(group[:label]),
                         *group.values_at(:matching, :included, :blank, :unknown, :outside_range), *exclusions]
        if group[:included].zero?
          csv << group_context
        else
          group[:rows].each do |label, count|
            next if count.zero?

            csv << [*group_context, spreadsheet_text(label), count, (count.fdiv(group[:included]) * 100).round(2),
                    split.percentage(label, count).round(2)]
          end
        end
      end
    end

    def spreadsheet_text(value)
      return value unless value.is_a?(String) && value.match?(/\A(?:[\t\r\n]|[[:space:]]*[=+\-@])/)

      "'#{value}"
    end
  end
end
