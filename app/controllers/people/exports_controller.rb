# frozen_string_literal: true

module People
  # Delivers the People CSV challenge and streams the full search after verification.
  class ExportsController < ApplicationController
    include GridSearchParameters
    include RenderCsv
    include SqlInjectionProtection

    prepend_before_action :authenticate_user!

    # Authorizes both the challenge and the verified download before constructing the search.
    def index
      authorize! :read, Person
      render_csv(
        'people', Person,
        path: download_people_csv_path,
        retry_path: people_path(format: :csv),
        values_for: SearchFields.method(:values)
      ) do
        @search = PersonSearch.generate(
          params: grid_search_params.except(:from, :to),
          user: current_user,
          creator_scope: creator_search_scope(Person)
        )
      end
    end
  end
end
