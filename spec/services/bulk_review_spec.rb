# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BulkReview do
  it 'attempts each unreviewed building once and counts partial failures' do
    reviewer = create(:builder)
    valid = create(:building)
    duplicate = Building.find(valid.id)
    invalid = create(:building)
    invalid.update_columns(name: 'X' * 256)
    already_reviewed = create(:building, :reviewed)

    expect(duplicate).not_to receive(:review!)
    expect(already_reviewed).not_to receive(:review!)
    result = described_class.call([valid, duplicate, invalid, already_reviewed], reviewer:)

    expect(result).to have_attributes(reviewed: 1, already_reviewed: 1, failures: 1)
    expect(valid.reload.reviewed_by).to eq(reviewer)
    expect(invalid.reload).not_to be_reviewed
  end

  it 'preserves the first reviewer and timestamp when a bulk selection becomes stale' do
    stale_record = create(:census1910_record)
    first_reviewer = create(:administrator)
    first_review = Census1910Record.find(stale_record.id).review!(first_reviewer).reload

    result = described_class.call([stale_record], reviewer: create(:administrator))

    expect(result).to have_attributes(reviewed: 0, already_reviewed: 1, failures: 0)
    expect(stale_record.reload).to have_attributes(
      reviewed_by: first_reviewer,
      reviewed_at: first_review.reviewed_at
    )
  end
end
