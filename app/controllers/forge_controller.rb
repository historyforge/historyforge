# frozen_string_literal: true

class ForgeController < ApplicationController
  include BotDetection
  include GridSearchParameters

  def photographs
    building = Building.find(params[:id])
    authorize! :read, building
    photos = building.photos.accessible_by(current_ability).joins(:file_attachment)
                     .in_chronological_order.order(:id)
    render json: {
      id: building.id, address: building.primary_street_address,
      url: building_path(building), can_edit: can?(:update, building),
      description: building.description&.to_plain_text,
      nearby: (building.lat? ? building.nearbys(0.1).accessible_by(current_ability).limit(8).includes(:addresses) : []).map { |neighbor|
        { id: neighbor.id, address: neighbor.primary_street_address }
      },
      photos: photos.map { |photo|
        { id: photo.id, caption: photo.caption, date: photo.date_text,
          description: photo.description, creator: photo.creator,
          url: photograph_path(photo), can_edit: can?(:update, photo),
          thumbnail: url_for(photo.file.variant(resize_to_limit: [320, 240])),
          image: url_for(photo.file.variant(resize_to_limit: [1600, 1200])) }
      }
    }
  end

  def index
    @kiosk = request.path_parameters[:kiosk] == true
    @layers = MapOverlay.visible_on_map(Current.locality_id)
    @search_params = grid_search_params(:people, :buildings, :facet, :split_by, :chart_mode, :order, summary_rows: {})
    @search_params[:s] = SearchQueryBuilder.parse_filters(@search_params[:s]).compact_blank if @search_params[:s]
    @census_urls = CensusYears.visible_to_user(user_signed_in?).index_with do |year|
      {
        search: census_search_path(year:),
        summary: census_summary_path(year:),
        filters: advanced_search_filters_census_records_path(year:, format: :json)
      }
    end
    @census_return = census_return_link
  end

  private

  # Only accept list and summary links for the visible federal census mapped in this Forge.
  # @return [Hash, nil] A checked relative URL and its label.
  def census_return_link
    year = @search_params[:people].to_s.to_i
    return if @kiosk || !CensusYears::YEARS.include?(year) || !can_census?(year)

    href = params[:census_return]
    return unless href.is_a?(String) && href.start_with?('/')

    path, query = href.split('?', 2)
    search, summary = @census_urls.fetch(year).values_at(:search, :summary)
    index = census_records_path(year:)
    case path
    when index, search, legacy_census_records_path(year:), legacy_census_search_path(year:)
      destination = path == index ? index : search
      { href: [destination, query].compact.join('?'), label: "Back to #{year} List" }
    when summary, legacy_year_census_summary_path(year:), legacy_census_summary_path(year:)
      { href: [summary, query].compact.join('?'), label: "Back to #{year} Summary" }
    end
  end
end
