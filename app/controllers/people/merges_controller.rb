# frozen_string_literal: true

module People
  # Previews and performs merges for readers with the Person merge ability.
  class MergesController < ApplicationController
    before_action :load_and_authorize
    rescue_from People::Merge::SamePerson, with: :reject_self_merge

    def new
      People::Merge.ensure_distinct!(source: @source, target: @target)
      @check = People::MergeEligibilityCheck.new(@source, @target)
      @check.perform
    end

    def create
      People::Merge.call(source: @source, target: @target)
      flash[:notice] = "The merge operation has been performed."
      redirect_to @target
    end

    private

    def load_and_authorize
      authorize! :merge, Person
      @target = Person.find params[:person_id]
      @source = Person.find params[:merge_id]
    end

    def reject_self_merge(error)
      flash[:error] = error.message
      redirect_to @target
    end
  end
end
