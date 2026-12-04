# frozen_string_literal: true

class PersonIndexSerializer < ApplicationSerializer
  def initialize(person, url_options:)
    super(person)
    @url_options = url_options
  end

  def serializable_hash
    { id:, name:, canonical_url:, detail_url:, birth_year:, death_year: }
  end

  delegate :id, :name, to: :object

  def canonical_url
    @canonical_url ||= routes.person_url(object, **canonical_url_options)
  end

  def detail_url
    routes.api_v1_person_url(object, **canonical_url_options)
  end

  def birth_year
    object.birth_year if object.is_birth_year_estimated == false
  end

  def death_year
    object.death_year if object.is_death_year_estimated == false
  end

  private

  def canonical_url_options
    @canonical_url_options ||= @url_options.merge(People::PublicUrlOptions.call)
  end

  def routes
    Rails.application.routes.url_helpers
  end
end
