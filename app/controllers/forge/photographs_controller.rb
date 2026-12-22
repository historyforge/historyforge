# frozen_string_literal: true

module Forge
  # Renders photographs inside Forge using the same association scopes as the full pages.
  class PhotographsController < ::PhotographsController
    layout 'forge_record'

    # Authorizes the photograph in its route's scope and links to the matching full page.
    # The response is marked no-store because photograph visibility depends on the reader.
    # @raise [ActiveRecord::RecordNotFound, CanCan::AccessDenied] A record is missing or the photograph is unreadable.
    def show
      no_store
      super
      @forge_record = @asset
      @forge_record_url = if @person
                            person_photograph_path(@person, @asset)
                          elsif @building
                            building_photograph_path(@building, @asset)
                          else
                            photograph_path(@asset)
                          end
    end
  end
end
