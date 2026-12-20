# frozen_string_literal: true

module CensusRecords
  class BulkUpdatesController < ApplicationController
    include CensusRoute

    before_action :authorize_bulk_update
    before_action :require_federal_bulk_storage
    before_action :load_search_criteria, only: %i[index new create]

    def index
      return redirect_census_url(census_bulk_index_path(**census_route_options)) if legacy_census_url?

      @bulk_updates = BulkUpdate.where(year:).page(params[:page] || 1).order('updated_at desc')
    end

    def show
      @bulk_update = BulkUpdate.where(year:).find(params[:id])
      return redirect_census_url(census_bulk_path(**census_route_options, id: @bulk_update.id)) if legacy_census_url?

      @search_token = search_token_for(@bulk_update)
    end

    def new
      return redirect_census_url(new_census_bulk_path(**census_route_options)) if legacy_census_url?

      @bulk_update = BulkUpdate.new(user: current_user, year:, search_criteria: @search_criteria)
    end

    def edit
      @bulk_update = BulkUpdate.where(year:).find(params[:id])
      return redirect_to(census_bulk_path(**census_route_options, id: @bulk_update.id)) if @bulk_update.records.exists?
      return redirect_census_url(edit_census_bulk_path(**census_route_options, id: @bulk_update.id)) if legacy_census_url?

      load_preview
    end

    def create
      @bulk_update = BulkUpdate.new(user: current_user, year:, search_criteria: @search_criteria)
      @bulk_update.attributes = params.require(:bulk_update).permit(:field)
      if @bulk_update.save
        redirect_to(edit_census_bulk_path(**census_route_options, id: @bulk_update.id))
      else
        render_form_with_errors(:new)
      end
    end

    def update
      @bulk_update = BulkUpdate.where(year:).find(params[:id])
      changes = params.require(:bulk_update).permit(:field, :value_from, :value_to, :confirm, :preview_token)

      completed = @bulk_update.with_lock do
        @bulk_update.records.exists? || preview_or_apply(changes)
      end

      if completed
        redirect_to(census_bulk_path(**census_route_options, id: @bulk_update.id))
      else
        render_form_with_errors(:edit)
      end
    end

    def destroy
      @bulk_update = BulkUpdate.where(year:).find(params[:id])
      search_token = search_token_for(@bulk_update)
      @bulk_update.destroy
      redirect_to(census_bulk_index_path(**census_route_options, search: search_token))
    end

    def resource_class
      census_definition.model
    end

    helper_method :resource_class

    private

    # Existing bulk updates store the federal year as their schedule identity.
    # Other schedules need distinct storage before they can use these endpoints.
    def require_federal_bulk_storage
      raise ActiveRecord::RecordNotFound unless census_definition == CensusRegistry.legacy_federal(year)
    end

    def authorize_bulk_update
      authorize!(:bulk_update, BulkUpdate)
    end

    def load_search_criteria
      @search_token = params[:search]
      return if @search_token.nil?

      raise SearchQueryBuilder::InvalidFilters unless @search_token.is_a?(String)

      user_id, search_year, criteria = BulkUpdate.search_verifier.verified(@search_token)
      raise SearchQueryBuilder::InvalidFilters unless user_id == current_user.id && search_year == year

      @search_criteria = criteria
    end

    def search_token_for(bulk_update)
      if bulk_update.search_criteria
        BulkUpdate.search_verifier.generate([current_user.id, year, bulk_update.search_criteria])
      end
    end

    def preview_or_apply(changes)
      confirmed = changes[:confirm] == '1'
      @records = []
      return false unless @bulk_update.update(changes.except(:confirm, :preview_token))

      load_preview(lock: confirmed)
      return false unless confirmed

      unless valid_preview?(changes[:preview_token])
        flash.now[:error] = 'The proposed change or matching records have changed. Review the updated preview before confirming.'
        return false
      end

      @bulk_update.perform(@records)
      flash[:notice] = "Bulk update completed! #{@records.size} record(s) were changed."
      true
    end

    def load_preview(lock: false)
      targets = @bulk_update.targets(creator_scope: creator_search_scope(resource_class)).order(:id)
      targets = targets.lock if lock
      @records = targets.to_a
      return if @records.empty?

      @preview_payload = preview_payload
      @preview_token = preview_verifier.generate(@preview_payload)
    end

    def valid_preview?(token)
      @preview_payload && token.is_a?(String) && preview_verifier.verified(token) == @preview_payload
    end

    def preview_payload
      ids = Digest::SHA256.hexdigest(@records.map(&:id).join(','))
      [current_user.id, @bulk_update.id, @bulk_update.field, @bulk_update.value_from, @bulk_update.value_to, ids]
    end

    def preview_verifier
      Rails.application.message_verifier('census-bulk-update-preview')
    end
  end
end
