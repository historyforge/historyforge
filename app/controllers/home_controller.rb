# frozen_string_literal: true

class HomeController < ApplicationController
  include CmsHandling

  before_action :load_announcement, only: :index

  # Serves the HTML landing page and returns HTTP 406 for unsupported formats.
  def index
    respond_to do |format|
      format.html { @html_title = 'Home - HistoryForge' }
      format.any { head :not_acceptable }
    end
  end

  def stats
    @localities = Locality.all
    @locality = @localities.find(params[:locality_id]) if params[:locality_id].present?
    @stats = CensusStats.new(locality: @locality)
  end

  def saved_searches; end

  def search_people
    @names = Person.autocomplete_name_matches(params[:term])
                   .limit(10)
                   .preload(:names)
                   .flat_map { |p| p.names.map { |name| { url: url_for(p), year: p.birth_year, name: name.name, sex: p.sex } } }
    render json: @names
  end

  def search_buildings
    @buildings = Building.joins(:addresses).includes(:addresses).ransack(street_address_cont: params[:term]).result
    @buildings = @buildings.limit(10) unless params[:unpaged]
    if params[:unpaged] && params[:term].size > 3
      @names = PgSearch::Document.ransack(content_cont: params[:term])
                                 .result.includes(searchable: { building: :addresses })
                                 .map(&:searchable)
                                 .map(&:building)
                                 .compact
                                 .uniq
      @buildings = @buildings.to_a.concat(@names)
    end
    render json: @buildings.map { |b| { url: url_for(b), id: b.id, name: b.full_street_address, lat: b.latitude, lon: b.longitude } }
  end

  private

  def load_announcement
    return unless AppConfig[:announcement_show]

    @announcement = {
      text: AppConfig[:announcement_text],
      url: AppConfig[:announcement_url]
    }
  end
end
