# frozen_string_literal: true

module Buildings
  class HistoryLink < Data.define(:predecessor, :successor, :transition_type, :effective_year)
    YEAR_LABELS = {
      'split' => 'First year recorded separately',
      'combination' => 'First year recorded as one dwelling',
    }.freeze

    def self.readable(links, endpoint, ability)
      links.select { |link| ability.can?(:read, link.public_send(endpoint)) }
           .sort_by { |link| [link.effective_year || Float::INFINITY, link.public_send("#{endpoint}_id")] }
    end

    def predecessor_id = predecessor.id
    def successor_id = successor.id
  end
end
