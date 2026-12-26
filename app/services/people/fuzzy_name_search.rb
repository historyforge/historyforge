# frozen_string_literal: true

module People
  # Keeps all terms on a single indexed spelling so the grid can show the matching cross-reference.
  class FuzzyNameSearch
    # A legacy index row can omit the preferred middle name. Only the preferred
    # first/last pair can use that evidence from the Person.
    MIDDLE_NAME_MATCH = <<~SQL.squish.freeze
      person_names.middle_name ILIKE :prefix OR
      (person_names.first_name = people.first_name AND person_names.last_name = people.last_name
       AND people.middle_name ILIKE :prefix)
    SQL

    # @param scope [ActiveRecord::Relation<Person>] People available to the caller.
    # @param query [String] Space-separated terms in any order. Three or more
    #   terms can include a middle name or initial alongside the given name and surname.
    # @return [ActiveRecord::Relation<Person>] Matches joined to their indexed names.
    def self.call(scope, query)
      terms = query.split
      terms.reduce(scope.joins(:names).group('people.id')) do |matches, term|
        prefix = "#{Person.sanitize_sql_like(term)}%"
        aliases = Nicknames.matches_for(term)
        ordinary = if aliases.one?
                     matches.where('person_names.last_name ILIKE :prefix OR person_names.first_name ILIKE :prefix', prefix:)
                   else
                     patterns = aliases.map { |name| Person.sanitize_sql_like(name) }
                     matches.where('person_names.first_name ILIKE ANY (ARRAY[?])', patterns)
                   end
        next ordinary if terms.size < 3

        ordinary.or(matches.where(MIDDLE_NAME_MATCH, prefix:))
      end
    end
  end
end
