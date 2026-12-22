# frozen_string_literal: true

module Buildings
  # A split or combination between two buildings, with an optional effective census year.
  class HistoryLink < Data.define(:predecessor, :successor, :transition_type, :effective_year)
    YEAR_LABELS = {
      'split' => 'First year recorded separately',
      'combination' => 'First year recorded as one dwelling',
    }.freeze

    def predecessor_id = predecessor.id
    def successor_id = successor.id
  end
end
