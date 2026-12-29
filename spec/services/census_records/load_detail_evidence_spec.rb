# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusRecords::LoadDetailEvidence do
  let(:household) { { locality: create(:locality), enum_dist: '8', family_id: '7', reviewed_at: Time.current } }
  let(:record) { create(:census1910_record, **household, line_number: 1) }
  let!(:member) { create(:census1910_record, **household, line_number: 2, notes: 'Full transcription') }
  let(:readable) { ->(row) { row.reviewed? } }

  it 'loads only display and authorization fields without narrowing the original household' do
    result = described_class.call(record:, readable:, suggest_matches: false)
    row = result.fellows.sole
    expect(row).to eq(member)
    expect(row.has_attribute?(:notes)).to be(false)
    expect(row).to be_readonly
    expect(record.fellows.to_a.sole.notes).to eq('Full transcription')
  end

  it 'retains creator and review information for household visibility checks' do
    creator = create(:active_user)
    own = create(:census1910_record, **household, line_number: 3, reviewed_at: nil, created_by: creator)
    create(:census1910_record, **household, line_number: 4, reviewed_at: nil, created_by: create(:active_user))
    ability = Ability.new(creator)

    result = described_class.call(record:, readable: ->(row) { ability.can?(:read, row) }, suggest_matches: false)
    expect(result.fellows).to eq([member, own])
  end

  it 'shares the complete household with the matcher' do
    result = described_class.call(record:, readable:, suggest_matches: true)
    expect(record.fellows).to be_loaded
    expect(result.fellows.sole).to equal(record.fellows.to_a.sole)
    expect(result.fellows.sole.notes).to eq('Full transcription')
  end
end
