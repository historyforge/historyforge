# frozen_string_literal: true

module CensusRecords
  # Creates People from transcribed Census records in the selected schedule.
  class PeopleController < ApplicationController
    include HasCensusDefinition
    include CensusFormReturns
    include GridSearchParameters

    prepend_before_action :authorize_schedule
    prepend_around_action :load_settings

    # Generates a Person only for operators allowed to edit or review this Census row.
    def create
      record = resource_class.find(params[:id])
      authorize! :read, record
      authorize! :update, record unless can?(:review, record)
      result = ::People::GenerateFromCensusRecord.call(record:)
      case result.status
      when :created
        flash[:notice] = 'A new person record has been created from this census record.'
      when :already_linked
        flash[:notice] = 'This census record is already linked to a person.'
      when :invalid
        flash[:error] = 'Unable to create a person record from this census record. ' \
                        "#{result.person.errors.full_messages.to_sentence}"
      end

      redirect_back_from_census_record(record)
    end

    # Generates people for unmatched rows in the bounded first page of results.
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
      counts = search.results.map { |record| ::People::GenerateFromCensusRecord.call(record:).status }.tally
      created = counts.fetch(:created, 0)
      already_linked = counts.fetch(:already_linked, 0)
      failed = counts.fetch(:invalid, 0)

      message = "Person records have been generated for #{created} census records."
      message += " #{already_linked} already linked." if already_linked.positive?
      message += " #{failed} failed validation." if failed.positive?
      flash[failed.positive? ? :error : :notice] = message
      redirect_back_from_census_search(census_search_path(**census_definition.route_options))
    end

    private

    def authorize_schedule
      permission_denied unless can_census?(year)
    end
  end
end
