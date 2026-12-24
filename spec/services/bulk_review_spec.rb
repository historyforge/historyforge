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
end
