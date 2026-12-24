# frozen_string_literal: true

module Buildings
  # Applies building and census filters consistently across the grid, detail page, and Forge.
  class SearchCriteria
    CENSUS_PARAMETERS = [:people, :census, :peopleScope, { peopleParams: {}, summary_rows: {} }, :peopleParams].freeze
    NAVIGATION_FILTERS = %i[people census peopleParams peopleScope summary_rows near buildingParams].freeze
    GRID_PARAMETERS = [*CENSUS_PARAMETERS, :near, :buildingParams, { buildingParams: {} }].freeze

    # @param filters [Hash] Permitted search filters from the request.
    # @param user [User, nil] The viewer, or nil for an anonymous request.
    # @param readable [#call] Checks whether the viewer may read a census year.
    # @param creator_scope [#call] Resolves the viewer's creator filter for a census model.
    def initialize(filters, user:, readable:, creator_scope:)
      @filters = filters
      @user = user
      @readable = readable
      @creator_scope = creator_scope
    end

    # @return [Hash] Census options for loading evidence on a building detail view.
    def evidence_options
      selected = definition
      { year: @filters[:people], census_definition: selected, census_search: search(selected) }
    end

    # @return [BuildingSearch] A search scoped to the viewer and the selected census.
    # @param list_ability [Ability, nil] Applies record visibility and deduplication for the ordinary list.
    def buildings(list_ability: nil)
      selected = definition
      BuildingSearch.generate(
        params: selected ? @filters.merge(people: selected.year) : @filters,
        user: @user, creator_scope: @creator_scope.call(Building), census_search: search(selected), list_ability:
      )
    end

    private

    # Year-only map links identify federal censuses. An explicit ID takes precedence.
    # @return [CensusDefinition, nil] The readable schedule, if one was selected.
    # @raise [ActiveRecord::RecordNotFound] The explicit schedule is unknown or unreadable.
    def definition
      if @filters[:census].present?
        definition = CensusRegistry.find(@filters[:census])
        raise ActiveRecord::RecordNotFound unless definition && @readable.call(definition.year)

        return definition
      end

      year = @filters[:people].to_s.to_i
      CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year) if @readable.call(year)
    end

    # @return [CensusRecordSearch, nil] The census search, if a schedule was selected.
    def search(definition)
      return unless definition

      scope = @filters[:peopleScope] if %w[unhoused unreviewed unmatched].include?(@filters[:peopleScope])
      CensusRecordSearch.generate(
        definition:, user: @user, creator_scope: @creator_scope.call(definition.model),
        params: { s: BuildingSearch.parse_params(@filters[:peopleParams]), scope:, summary_rows: @filters[:summary_rows] }
      )
    end
  end
end
