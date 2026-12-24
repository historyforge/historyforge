# frozen_string_literal: true

# Reviews records already selected by the caller, preserving any range.
class BulkReview
  Result = Data.define(:reviewed, :already_reviewed, :failures)

  # @param records [Enumerable<Moderation>] Preselected records, which may contain duplicate IDs.
  # @param reviewer [User] The user who approved the records.
  # @return [Result] Counts of new reviews, existing reviews, and failed attempts.
  def self.call(records, reviewer:)
    reviewed = 0
    already_reviewed = 0
    failures = 0
    records.to_a.uniq(&:id).each do |record|
      record.with_lock do
        if record.reviewed?
          already_reviewed += 1
        else
          record.review!(reviewer)
          if record.reviewed?
            reviewed += 1
          else
            failures += 1
          end
        end
      end
    end

    Result.new(reviewed:, already_reviewed:, failures:)
  end
end
