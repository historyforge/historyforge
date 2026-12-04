# frozen_string_literal: true

class SitemapsController < ActionController::API
  include LoadSettings

  before_action :check_public_indexing
  before_action :check_public_people, only: :people

  def index
    shard_urls = buildings_sitemap.shard_urls
    shard_urls += people_sitemap.shard_urls if Setting.can_people_public?
    render_sitemap Sitemap.index(shard_urls)
  end

  def people
    render_sitemap people_sitemap.people(params[:shard].to_i)
  end

  def buildings
    render_sitemap buildings_sitemap.buildings(params[:shard].to_i)
  end

  private

  def people_sitemap
    People::Sitemap.new(url_options: url_options.except(:_recall))
  end

  def buildings_sitemap
    Buildings::Sitemap.new(url_options: url_options.except(:_recall))
  end

  def render_sitemap(xml)
    return head :not_found unless xml

    render xml:
  end

  def check_public_indexing
    head :not_found if ENV['DISALLOW_INDEXING'] == 'true'
  end

  def check_public_people
    head :not_found unless Setting.can_people_public?
  end
end
