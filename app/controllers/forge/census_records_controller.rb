# frozen_string_literal: true

module Forge
  # Renders census records selected in the map's record viewer.
  class CensusRecordsController < ApplicationController
    include CensusRoute
    include RecordNavigationContext

    layout 'forge_record'

    # Serves uncached HTML after checking both schedule and row visibility.
    def show
      no_store
      response.set_header('X-Robots-Tag', 'noindex, nofollow')
      response.set_header('X-HistoryForge-Census-Cache', 'BYPASS') if DetailPages::Cache.enabled?
      respond_to do |format|
        format.html { render_record }
        format.any { head :not_acceptable }
      end
    end

    private

    # Preserves only explicit grid criteria for visitors opening the full record.
    def render_record
      return permission_denied unless can_census?(year)

      @forge_record = resource_class.find(params[:id])
      authorize! :read, @forge_record
      criteria = explicit_grid_navigation(*CensusRoute::NAVIGATION_FILTERS)
      @forge_record_url = census_record_path(**census_route_options, id: @forge_record.id, navigation: criteria)
      render :show, locals: { page: build_page(@forge_record, criteria) }
    end

    # @param record [CensusRecord] The authorized row to display.
    # @param criteria [Hash, nil] Explicit navigation carried by the source link.
    # @return [CensusRecords::ShowViewModel]
    def build_page(record, criteria)
      navigation = ::CensusRecords::ShowViewModel::Navigation.new(criteria:, search: nil)
      ::CensusRecords::BuildDetailPage.call(
        record:, ability: current_ability, readable: method(:census_record_readable?),
        people_visible: can_people?, public_document: false, navigation:, url_options: url_options.except(:_recall)
      ).page
    end
  end
end
