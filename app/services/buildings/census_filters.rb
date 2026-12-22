# frozen_string_literal: true

module Buildings
  # Resolves the census schedule and criteria shared by the building grid and detail views.
  class CensusFilters
    PARAMETERS = [:people, :census, :peopleScope, { peopleParams: {}, summary_rows: {} }, :peopleParams].freeze

    # @param filters [Hash] Permitted census filters from the map or building request.
    # @param user [User, nil] The viewer, or nil for an anonymous request.
    # @param readable [#call] Checks whether the viewer may read a census year.
    # @param creator_scope [#call] Resolves the viewer's creator filter for a census model.
    def initialize(filters, user:, readable:, creator_scope:)
      @filters = filters
      @user = user
      @readable = readable
      @creator_scope = creator_scope
    end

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
