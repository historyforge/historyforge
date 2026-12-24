# frozen_string_literal: true

module CensusRecords
  # Reviews Census records within the schedule selected by the URL.
  class ReviewsController < ApplicationController
    include HasCensusDefinition
    include CensusFormReturns
    include GridSearchParameters

    prepend_before_action :authorize_schedule
    prepend_around_action :load_settings

    def create
      record = resource_class.find(params[:id])
      authorize! :review, record
      already_reviewed = record.with_lock do
        existing = record.reviewed?
        record.review!(current_user) unless existing
        existing
      end

      if already_reviewed
        flash[:notice] = 'This census record was already reviewed.'
      elsif record.reviewed?
        flash[:notice] = 'The census record is marked as reviewed and available for public view.'
      else
        flash[:error] = "The census record could not be reviewed. #{record.errors.full_messages.to_sentence}"
      end
      redirect_back_from_census_record(record)
    end

    def bulk_create
      authorize! :review, resource_class
      authorize! :read, resource_class
      criteria = grid_search_params(*SearchCriteria::GRID_PARAMETERS).merge(from: 0, to: SearchCriteria::BULK_LIMIT)
      search = CensusRecordSearch.generate(
        params: criteria,
        definition: census_definition,
        user: current_user,
        creator_scope: creator_search_scope(resource_class)
      )
      result = BulkReview.call(search.scoped, reviewer: current_user)
      message = "#{helpers.pluralize(result.reviewed, 'census record')} marked as reviewed. " \
                "#{result.already_reviewed} already reviewed. #{result.failures} failed."
      flash[result.failures.positive? ? :error : :notice] = message
      redirect_back_from_census_search(census_search_path(**census_definition.route_options))
    end

    private

    def authorize_schedule
      permission_denied unless can_census?(year)
    end
  end
end
