# frozen_string_literal: true

module CensusRecords
  # Supplies transcription suggestions from the schedule in the URL.
  class AutocompleteController < ApplicationController
    include HasCensusDefinition

    prepend_before_action :authorize_schedule
    prepend_around_action :load_settings

    # @return [void] Attribute suggestions from the relevant vocabulary or recorded values.
    def index
      results = AttributeAutocomplete.new(
        attribute: params[:attribute],
        term: params[:term],
        year: census_definition.year,
        resource_class: census_definition.model,
        ability: current_ability
      ).perform
      render json: results
    end

    # @return [void] Building choices matching the submitted address and locality.
    def buildings
      record = census_definition.model.new(
        street_house_number: params[:house],
        street_prefix: params[:prefix],
        street_name: params[:street],
        street_suffix: params[:suffix],
        locality_id: params[:locality_id]
      )
      record.auto_strip_attributes
      scope = TranscriptionBuildingScope.call(ability: current_ability, resource_class: census_definition.model)
      render json: Buildings::PossibleMatches.perform(record, scope:)
    end

    private

    def authorize_schedule
      permission_denied unless can_census?(census_definition.year)
    end
  end
end
