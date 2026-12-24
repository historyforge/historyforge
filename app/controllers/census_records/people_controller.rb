# frozen_string_literal: true

module CensusRecords
  # Creates People from transcribed Census records in the selected schedule.
  class PeopleController < ApplicationController
    include HasCensusDefinition
    include CensusFormReturns
    include GridSearchParameters

    prepend_before_action :authorize_schedule
    prepend_around_action :load_settings

    def create
      authorize! :create, resource_class
      record = resource_class.find(params[:id])
      person = ::People::GenerateFromCensusRecord.call(record:)
      if person.persisted?
        flash[:notice] = 'A new person record has been created from this census record.'
      else
        message = 'Unable to create a person record from this census record.'
        flash[:error] = [message, person.errors.full_messages.to_sentence.presence].compact.join(' ')
      end

      redirect_back_from_census_record(record)
    end

    # Generates people for unmatched rows in the first 100 results.
    def bulk_create
      authorize! :review, resource_class
      authorize! :read, resource_class
      criteria = grid_search_params(*SearchCriteria::GRID_PARAMETERS).merge(from: 0, to: 100)
      search = CensusRecordSearch.generate(
        params: criteria,
        definition: census_definition,
        user: current_user,
        creator_scope: creator_search_scope(resource_class)
      )
      count = search.results.count do |record|
        record.person_id.nil? && ::People::GenerateFromCensusRecord.call(record:).persisted?
      end

      flash[:notice] = "Person records have been generated for #{count} census records."
      redirect_back_from_census_search(census_search_path(**census_definition.route_options))
    end

    private

    def authorize_schedule
      permission_denied unless can_census?(year)
    end
  end
end
