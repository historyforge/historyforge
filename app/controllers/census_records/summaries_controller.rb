# frozen_string_literal: true

module CensusRecords
  class SummariesController < ApplicationController
    include GridSearchParameters
    include VerifyCsvDownload

    prepend_before_action :check_access
    prepend_around_action :load_settings

    # Redirects old report links, including CSV exports, with the query string intact.
    def legacy
      path = census_summary_path(year:, format: request.path_parameters[:format])
      location = [path, request.query_string.presence].compact.join('?')
      response.headers['X-Robots-Tag'] = VerifyCsvDownload::ROBOTS_TAG if request.format.csv?
      redirect_to location, allow_other_host: false, status: :moved_permanently
    end

    def show
      authorize! :read, resource_class
      response.headers['X-Robots-Tag'] = 'noindex'
      return if request.format.csv? && !verify_csv_download(path: census_summary_path(year:, format: :csv))

      @report = CensusSummaries::Report.new(
        year:, params: grid_search_params(:locality_slug, :summary_locality, :facet, :split_by, :chart_mode, :chart_page, :order, summary_rows: {}),
        user: current_user, creator_scope: creator_search_scope(resource_class)
      )
      @page_title = @report.title
      if request.format.csv?
        return head :bad_request unless @report.statistics

        return send_data CensusSummaries::CsvExport.new(@report).generate,
                         filename: "historyforge-#{year}-#{@report.field}-summary.csv", type: 'text/csv; charset=utf-8'
      end

      available_years = CensusYears::YEARS.select { |candidate| can_census?(candidate) }
      @year_navigation = CensusSummaries::YearNavigation.new(@report, available_years, &method(:creator_search_scope))
    rescue CensusSummaries::Report::InvalidSelection
      head :bad_request
    end

    def summary_locality_return_path
      census_summary_path(@report.locality_return_params.symbolize_keys) if @report
    end

    def summary_locality_id
      @report&.locality_id
    end
    helper_method :summary_locality_return_path, :summary_locality_id

    def year
      params[:year].to_i
    end

    helper_method :year, :resource_class

    private

    def check_access
      permission_denied unless can_census?(year)
    end

    def resource_class
      CensusYears.class_for(year)
    end
  end
end
