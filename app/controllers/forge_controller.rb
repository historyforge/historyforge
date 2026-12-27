# frozen_string_literal: true

class ForgeController < ApplicationController
  include GridSearchParameters

  # Only signed-in readers receive summary destinations in the map state.
  def index
    @kiosk = request.path_parameters[:kiosk] == true
    @layers = MapOverlay.visible_on_map(Current.locality_id)
    @search_params = grid_search_params(:census, :people, :buildings, :facet, :split_by, :chart_mode, :order, summary_rows: {})
    @search_params[:s] = SearchQueryBuilder.parse_filters(@search_params[:s]).compact_blank if @search_params[:s]
    @censuses = CensusRegistry.all.filter_map do |definition|
      year = definition.year
      next unless can_census?(year)

      jurisdiction = definition.jurisdiction
      {
        id: definition.id, year:, jurisdiction:, name: definition.name,
        search: census_search_path(jurisdiction:, year:),
        summary: (census_summary_path(jurisdiction:, year:) if user_signed_in?)
      }
    end
    @census_return = census_return_link
  end

  private

  # @return [Hash, nil] The visible census selected explicitly or by an old federal year link.
  def selected_census
    if @search_params[:census].present?
      @censuses.find { |census| census[:id] == @search_params[:census] }
    else
      year = @search_params[:people].to_s.to_i
      @censuses.find { |census| census[:jurisdiction] == CensusRegistry::FEDERAL_JURISDICTION && census[:year] == year }
    end
  end

  # @return [Hash, nil] A return link confined to the selected census's list or summary.
  def census_return_link
    href = params[:census_return]
    return if @kiosk || !href.is_a?(String) || !href.start_with?('/')

    census = selected_census
    return unless census

    year, jurisdiction, search, summary = census.values_at(:year, :jurisdiction, :search, :summary)
    index = census_records_path(jurisdiction:, year:)
    paths = { index => index, search => search }
    paths[summary] = summary if summary
    federal = jurisdiction == CensusRegistry::FEDERAL_JURISDICTION
    if federal
      paths[legacy_census_records_path(year:)] = search
      paths[legacy_census_search_path(year:)] = search
      if summary
        paths[legacy_year_census_summary_path(year:)] = summary
        paths[legacy_census_summary_path(year:)] = summary
      end
    end

    path, query = href.split('?', 2)
    destination = paths[path]
    return unless destination

    census_label = federal ? year : census[:name]
    view_label = destination == summary ? 'Summary' : 'List'
    { href: [destination, query].compact.join('?'), label: "Back to #{census_label} #{view_label}" }
  end
end
