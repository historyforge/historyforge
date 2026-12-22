# frozen_string_literal: true

module Forge
  # Shares the building read boundary for Forge's JSON responses.
  class BuildingResponsesController < ApplicationController
    wrap_parameters format: []

    private

    # @raise [ActiveRecord::RecordNotFound, CanCan::AccessDenied] The building is missing or unreadable.
    def load_readable_building
      @building = Building.find(params[:id])
      authorize! :read, @building
    end

    # Preserves the detail URL's cache reporting for the Forge representation.
    def limit_detail_caching
      no_store if user_signed_in?
      return unless DetailPages::Cache.enabled?

      response.set_header('X-HistoryForge-Buildings-Cache', 'BYPASS')
      Rails.logger.info("#{Buildings::DetailPageCache::LOG_LABEL} status=BYPASS")
    end
  end
end
