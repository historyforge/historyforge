# frozen_string_literal: true

module Buildings
  # Resolves transition links to buildings the current reader can see.
  class LoadHistory
    # @param building [Building] The building whose history is being presented.
    # @param ability [Ability] Determines which other buildings are readable.
    def initialize(building:, ability:)
      @building = building
      @ability = ability
    end

    # @return [Array<HistoryLink>] Links from readable predecessors.
    def incoming
      @incoming ||= readable(@building.incoming_history, &:predecessor)
    end

    # @return [Array<HistoryLink>] Links to readable successors.
    def outgoing
      @outgoing ||= readable(@building.outgoing_history, &:successor)
    end

    private

    # Undated links follow dated links. Use the endpoint ID for ties.
    def readable(links, &endpoint)
      links.select { |link| @ability.can?(:read, endpoint.call(link)) }
           .sort_by { |link| [link.effective_year || Float::INFINITY, endpoint.call(link).id] }
    end
  end
end
