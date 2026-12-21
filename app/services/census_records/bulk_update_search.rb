# frozen_string_literal: true

module CensusRecords
  # Carries an authorized search from the census grid to the bulk-update form.
  module BulkUpdateSearch
    # @return [String] A token bound to the requesting user and exact census.
    def self.token(user:, definition:, criteria:)
      BulkUpdate.search_verifier.generate([user.id, definition.id, criteria])
    end

    # @return [Hash] The criteria captured by the grid.
    # @raise [SearchQueryBuilder::InvalidFilters] For a token outside the current user or census.
    def self.criteria_for(token, user:, definition:)
      raise SearchQueryBuilder::InvalidFilters unless token.is_a?(String)

      user_id, census_id, criteria = BulkUpdate.search_verifier.verified(token)
      # Open forms may carry an integer year from the federal-only implementation.
      if census_id.is_a?(Integer)
        census_id = CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, census_id)&.id
      end
      raise SearchQueryBuilder::InvalidFilters unless user_id == user.id && census_id == definition.id

      criteria
    end
  end
end
