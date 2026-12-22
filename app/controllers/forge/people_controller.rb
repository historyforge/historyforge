# frozen_string_literal: true

module Forge
  class PeopleController < ApplicationController
    layout 'forge_record'

    # Renders a readable person and their authorized census evidence for the map.
    # The response can contain editor controls and always bypasses shared caching.
    def show
      no_store
      response.set_header('X-HistoryForge-People-Cache', 'BYPASS') if DetailPages::Cache.enabled?

      @forge_record = Person.find(params[:id])
      authorize! :read, @forge_record
      @forge_record_url = person_path(@forge_record)
      page = ::People::BuildDetailPage.call(
        person: @forge_record,
        census_readable: method(:census_record_readable?),
        ability: current_ability,
        url_options: url_options.except(:_recall),
        navigation: nil
      )
      render :show, locals: { page: }
    end
  end
end
