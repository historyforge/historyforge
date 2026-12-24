# frozen_string_literal: true

module Admin
  # Rebuilds the Census transcription search documents across federal years.
  class SearchIndexesController < ApplicationController
    def create
      authorize! :manage, :all
      CensusYears.each do |year|
        CensusRecord.for_year(year).rebuild_pg_search_documents
      end
      flash[:notice] = 'Census search indexes rebuilt.'
      redirect_back_or_to(root_path)
    end
  end
end
