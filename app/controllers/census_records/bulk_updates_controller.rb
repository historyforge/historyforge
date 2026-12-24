# frozen_string_literal: true

module CensusRecords
  class BulkUpdatesController < ApplicationController
    include HasCensusDefinition

    before_action :authorize_bulk_update
    before_action :load_search_criteria, only: %i[index new create]

    def index
      @bulk_updates = census_bulk_updates.page(params[:page] || 1).order('updated_at desc')
    end

    def show
      @bulk_update = census_bulk_updates.find(params[:id])
      @search_token = search_token_for(@bulk_update)
    end

    def new
      @bulk_update = census_bulk_updates.new(user: current_user, search_criteria: @search_criteria)
    end

    def edit
      @bulk_update = census_bulk_updates.find(params[:id])
      return redirect_to(census_bulk_path(**census_route_options, id: @bulk_update.id)) if @bulk_update.records.exists?
      unless @bulk_update.editable_fields.include?(@bulk_update.field)
        @bulk_update.errors.add(:field, :inclusion)
        @records = []
        return render_form_with_errors(:edit)
      end

      load_preview
    end

    def create
      @bulk_update = census_bulk_updates.new(user: current_user, search_criteria: @search_criteria)
      @bulk_update.attributes = params.require(:bulk_update).permit(:field)
      if @bulk_update.save
        redirect_to(edit_census_bulk_path(**census_route_options, id: @bulk_update.id))
      else
        render_form_with_errors(:new)
      end
    end

    def update
      @bulk_update = census_bulk_updates.find(params[:id])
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
      @bulk_update = census_bulk_updates.find(params[:id])
      search_token = search_token_for(@bulk_update)
      canceled = @bulk_update.with_lock do
        @bulk_update.destroy! unless @bulk_update.records.exists?
      end

      if canceled
        redirect_to census_bulk_index_path(**census_route_options, search: search_token), status: :see_other
      else
        flash[:error] = 'A completed bulk update cannot be canceled.'
        redirect_to census_bulk_path(**census_route_options, id: @bulk_update.id), status: :see_other
      end
    end

    private

    # Scope both record lookup and new updates to the schedule selected in the route.
    def census_bulk_updates
      BulkUpdate.for_census(census_definition)
    end

    def authorize_bulk_update
      return permission_denied unless can_census?(year)

      authorize!(:bulk_update, BulkUpdate)
    end

    def load_search_criteria
      @search_token = params[:search]
      return if @search_token.nil?

      @search_criteria = BulkUpdateSearch.criteria_for(@search_token, user: current_user, definition: census_definition)
    end

    def search_token_for(bulk_update)
      if bulk_update.search_criteria
        BulkUpdateSearch.token(user: current_user, definition: census_definition, criteria: bulk_update.search_criteria)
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

      apply_updates
    end

    # Rebuild the preview from persisted rows after the model rolls back the replacement.
    def apply_updates
      @bulk_update.perform(@records)
      flash[:notice] = "Bulk update completed! #{@records.size} record(s) were changed."
      true
    rescue ActiveRecord::RecordInvalid => error
      record = error.record
      raise unless @records.any? { |target| target.equal?(record) }

      flash.now[:error] = "Could not update Census record ##{record.id}. #{record.errors.full_messages.to_sentence}"
      load_preview
      false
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
