# frozen_string_literal: true

module People
  # Supplies person suggestions to media forms.
  class AutocompleteController < ApplicationController
    before_action :require_people_visibility

    # Returns up to ten matches by primary or alternate name as JSON.
    def index
      authorize! :read, Person
      term = params[:term].to_s.strip
      return render json: [] if term.empty?

      people = Person.name_fuzzy_matches(term)
                     .limit(10)
                     .preload(:names)
      data = people.map do |person|
        {
          id: person.id,
          years: person.years,
          birth_year: person.birth_year,
          death_year: person.death_year,
          name: person.name,
          see_names: person.names.map(&:name),
          sex: person.sex,
        }
      end
      render json: data
    end
  end
end
