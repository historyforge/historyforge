# frozen_string_literal: true

# The Forge page has a special query for optimization purposes. This takes the standard search object and
# converts it into the optimized query, and serves the results to the controller.
class ForgeQuery
  include FastMemoize
  include ActionView::Helpers::NumberHelper
  include ActionView::Helpers::TextHelper

  # @param ability [Ability] The map viewer's building read permissions.
  def initialize(search, ability:, photo_scope: nil)
    @search = search
    @photo_scope = photo_scope
    @ability = ability
  end

  # This serves the Forge with a raw list of building ids with lat/lng
  def to_json(*_)
    "{\"buildings\": #{query['data'] || 'null'}, \"meta\": {\"info\": \"#{info}\"}}"
  end

  private

  attr_accessor :search

  delegate :scoped, to: :search

  def info
    if query['data'].nil?
      'Found no results'
    elsif @photo_scope
      "Showing #{pluralize_with_delimiter query['meta'] || 0, 'building'} with photographs."
    elsif @search.num_residents
      "Found #{pluralize_with_delimiter @search.num_residents, 'person'} in #{pluralize_with_delimiter query['meta'], 'building'}."
    else
      "Showing #{pluralize_with_delimiter query['meta'] || 0, 'building'}."
    end
  end

  def pluralize_with_delimiter(count, singular, plural = nil)
    pluralize(number_with_delimiter(count), singular, plural)
  end

  def query
    records = scoped.merge(Building.accessible_by(@ability, :read))
    if @photo_scope
      photographed = Building.joins(:photos).where(photographs: { id: @photo_scope.select(:id) })
      records = records.where(id: photographed.select(:id))
    end
    sql = records.select('buildings.id,buildings.lat,buildings.lon').to_sql
    sql = "select array_to_json(array_agg(row_to_json(t))) as data, count(*) as meta from (#{sql}) t"
    ActiveRecord::Base.connection.execute(sql).first
  end
  memoize :query
end
