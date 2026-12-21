# frozen_string_literal: true

class ForgeController < ApplicationController
  include BotDetection
  include GridSearchParameters

  # Returns place details and images for the Forge overlays, scoped to readable records.
  # Photograph URLs retain the selected building in the full record's breadcrumb.
  # @return [void]
  def photographs
    building = Building.find(params[:id])
    authorize! :read, building
    photos = building.photos.accessible_by(current_ability).joins(:file_attachment)
                     .in_chronological_order.order(:id)
    render json: {
      id: building.id, address: building.primary_street_address,
      url: building_path(building), can_edit: can?(:update, building),
      description_html: description_html(building.description),
      nearby: (building.lat? ? building.nearbys(0.1).accessible_by(current_ability).limit(8).includes(:addresses) : []).map { |neighbor|
        { id: neighbor.id, address: neighbor.primary_street_address }
      },
      photos: photos.map { |photo|
        { id: photo.id, caption: photo.caption, date: photo.date_text,
          description: photo.description, creator: photo.creator,
          url: building_photograph_path(building, photo), can_edit: can?(:update, photo),
          thumbnail: url_for(photo.file.variant(resize_to_limit: [320, 240])),
          image: url_for(photo.file.variant(resize_to_limit: [1600, 1200])) }
      }
    }
  end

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
        summary: census_summary_path(jurisdiction:, year:)
      }
    end
    @census_return = census_return_link
  end

  private

  # Preserves authored links and linkifies bare URLs before sanitizing the HTML for React.
  # @param description [ActionText::RichText] The building description, which may be blank.
  # @return [String, nil] Restricted HTML with links that open without leaving the map.
  def description_html(description)
    return if description.blank?

    linked = helpers.auto_link(description.body.to_html, link: :urls, sanitize: false)
    safe_html = helpers.sanitize(linked, tags: %w[a b blockquote br div em i li ol p s strong u ul], attributes: %w[href])
    fragment = Nokogiri::HTML5.fragment(safe_html)
    fragment.css('a[href]').each do |link|
      link['target'] = '_blank'
      link['rel'] = 'noopener noreferrer'
    end
    fragment.to_html
  end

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
    paths = { index => index, search => search, summary => summary }
    federal = jurisdiction == CensusRegistry::FEDERAL_JURISDICTION
    if federal
      paths.merge!(
        legacy_census_records_path(year:) => search, legacy_census_search_path(year:) => search,
        legacy_year_census_summary_path(year:) => summary, legacy_census_summary_path(year:) => summary
      )
    end

    path, query = href.split('?', 2)
    destination = paths[path]
    return unless destination

    census_label = federal ? year : census[:name]
    view_label = destination == summary ? 'Summary' : 'List'
    { href: [destination, query].compact.join('?'), label: "Back to #{census_label} #{view_label}" }
  end
end
