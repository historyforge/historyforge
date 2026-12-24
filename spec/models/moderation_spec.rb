# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Moderation do
  it 'saves an unreviewed record once and skips another save after review' do
    record = create(:building)
    reviewer = create(:user)
    expect(record).to receive(:save).once.and_call_original

    expect(record.review!(reviewer)).to eq(record)
    expect(record.review!(create(:user))).to be_nil
    expect(record.reload.reviewed_by).to eq(reviewer)
  end

  it 'returns the invalid record with errors and removes staged review metadata' do
    record = create(:building)
    record.name = 'X' * 256

    expect(record.review!(create(:user))).to eq(record)
    expect(record.errors[:name]).to be_present
    expect(record).to have_attributes(reviewed_at: nil, reviewed_by: nil)
    expect(record.reload).not_to be_reviewed
  end
end
