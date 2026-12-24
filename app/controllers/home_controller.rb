# frozen_string_literal: true

class HomeController < ApplicationController
  include CmsHandling

  before_action :load_announcement, only: :index
  before_action :normalize_autocomplete_term, only: %i[search_people search_buildings]

  # Serves the HTML landing page and returns HTTP 406 for unsupported formats.
  def index
    @html_title = 'Home - HistoryForge'
  end

  def stats
    @localities = Locality.all
    @locality = @localities.find(params[:locality_id]) if params[:locality_id].present?
    @stats = CensusStats.new(locality: @locality)
  end

  def saved_searches; end

  # Returns name suggestions for the home-page autocomplete.
  def search_people
    @names = Person.accessible_by(current_ability)
                   .autocomplete_name_matches(@autocomplete_term)
                   .limit(10)
                   .preload(:names)
                   .flat_map { |p| p.names.map { |name| { url: url_for(p), year: p.birth_year, name: name.name, sex: p.sex } } }
    render json: @names
  end

  # Returns address suggestions for the home-page autocomplete.
  def search_buildings
    buildings = Building.accessible_by(current_ability)
                        .joins(:addresses)
                        .ransack(street_address_cont: @autocomplete_term)
                        .result
                        .distinct
                        .preload(:addresses, :locality)
                        .limit(10)
    render json: buildings.map { |b| { url: url_for(b), id: b.id, name: b.full_street_address, lat: b.latitude, lon: b.longitude } }
  end

  private

  # These JSON endpoints accept a single text term and do not search for blank input.
  def normalize_autocomplete_term
    term = params[:term]
    return head :bad_request unless term.is_a?(String)

    @autocomplete_term = term.squish
    render json: [] if @autocomplete_term.empty?
  end

  def load_announcement
    return unless AppConfig[:announcement_show]

    @announcement = {
      text: AppConfig[:announcement_text],
      url: AppConfig[:announcement_url]
    }
  end
end
