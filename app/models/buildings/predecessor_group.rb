# frozen_string_literal: true

module Buildings
  # One set of editor selections sharing a transition type and year.
  class PredecessorGroup
    include ActiveModel::Model

    attr_accessor :transition_type, :effective_year
    attr_writer :predecessor_ids

    def self.from_attributes(attributes)
      rows = attributes.respond_to?(:values) ? attributes.values : Array(attributes)
      rows.map { |row| new(row) }
    end

    def predecessor_ids
      Array(@predecessor_ids).compact_blank.map { |id| Integer(id.to_s, 10, exception: false) || id }
    end
  end
end
