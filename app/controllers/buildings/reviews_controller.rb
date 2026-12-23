# frozen_string_literal: true

module Buildings
  # Publishes individual buildings and the selected range of a bulk review.
  class ReviewsController < ApplicationController
    include GridSearchParameters

    wrap_parameters format: []

    def create
      building = Building.find(params[:id])
      authorize! :review, building
      building.with_lock { building.review!(current_user) }

      if building.reviewed?
        redirect_to building, notice: 'Building reviewed.'
      else
        flash[:error] = "Building could not be reviewed. #{building.errors.full_messages.to_sentence}"
        redirect_to building
      end
    end

    def bulk_create
      authorize! :review, Building
      authorize! :read, Building
      filters = grid_search_params(*SearchCriteria::GRID_PARAMETERS)
      search = SearchCriteria.new(
        filters,
        user: current_user,
        readable: method(:can_census?),
        creator_scope: method(:creator_search_scope)
      ).buildings

      failures = 0
      reviewed = 0
      search.scoped.to_a.uniq(&:id).each do |building|
        next if building.reviewed?

        building.review!(current_user)
        if building.reviewed?
          reviewed += 1
        else
          failures += 1
        end
      end

      message = helpers.pluralize(reviewed, 'building') + ' marked as reviewed.'
      if failures.positive?
        flash[:error] = "#{message} Could not review #{helpers.pluralize(failures, 'building')}."
        redirect_back fallback_location: buildings_path
      else
        redirect_back fallback_location: buildings_path, notice: message
      end
    end
  end
end
