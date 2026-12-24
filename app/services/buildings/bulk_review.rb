# frozen_string_literal: true

module Buildings
  # Reviews the buildings already selected by the caller's scoped search.
  class BulkReview
    Result = Data.define(:reviewed, :failures)

    # @param records [Enumerable<Building>] The existing selection, including any requested range.
    # @param reviewer [User] The user who approved the records.
    # @return [Result] Counts of newly reviewed buildings and failed attempts.
    def self.call(records, reviewer:)
      reviewed = 0
      failures = 0
      records.to_a.uniq(&:id).each do |building|
        next if building.reviewed?

        building.review!(reviewer)
        if building.reviewed?
          reviewed += 1
        else
          failures += 1
        end
      end

      Result.new(reviewed:, failures:)
    end
  end
end
