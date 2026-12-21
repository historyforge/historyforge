# frozen_string_literal: true

# Serves the public sitemap index and its ID-range shards.
class SitemapsController < ActionController::API
  include LoadSettings

  before_action :check_public_indexing
  before_action :check_public_people, only: :people

  def index
    render_sitemap Sitemap.index(url_options: sitemap_url_options, people_public: Setting.can_people_public?)
  end

  def people
    render_sitemap People::Sitemap.new(url_options: sitemap_url_options).people(params[:shard].to_i)
  end

  def buildings
    render_sitemap Buildings::Sitemap.new(url_options: sitemap_url_options).buildings(params[:shard].to_i)
  end

  # Resolves a registered schedule and checks its current public indexing eligibility.
  def census
    definition = CensusRegistry.for_jurisdiction(params[:jurisdiction], params[:year])
    return sitemap_not_found unless definition

    access = CensusRecords::PublicAccess.new(definition)
    return sitemap_not_found unless access.indexable?

    render_sitemap CensusRecords::Sitemap.new(access:, url_options: sitemap_url_options).records(params[:shard].to_i)
  end

  private

  def sitemap_url_options
    url_options.except(:_recall)
  end

  # Revalidate stored responses so visibility changes take effect on the next request.
  def render_sitemap(document)
    return sitemap_not_found unless document

    return unless stale?(etag: document.fetch(:etag), public: true, cache_control: { no_cache: true })

    render xml: document.fetch(:xml)
  end

  def sitemap_not_found
    no_store
    head :not_found
  end

  def check_public_indexing
    sitemap_not_found if ENV['DISALLOW_INDEXING'] == 'true'
  end

  def check_public_people
    sitemap_not_found unless Setting.can_people_public?
  end
end
