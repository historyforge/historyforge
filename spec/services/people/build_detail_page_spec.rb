# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::BuildDetailPage do
  let(:person) { create(:person) }
  let(:household) { { locality: create(:locality), family_id: '7', enum_dist: '2', reviewed_at: Time.current } }
  let!(:anchor) { create(:census1910_record, **household, person:, line_number: 1, relation_to_head: 'Head') }
  let!(:peer) do
    create(:census1910_record, **household, person: create(:person), line_number: 2,
                               relation_to_head: 'Son', notes: 'Full transcription')
  end
  let(:ability) { Ability.new(nil) }
  let(:readable) { ->(row) { ability.can?(:read, row) } }

  def page
    detail_person = described_class.find_person(person.id)
    described_class.call(person: detail_person, census_readable: readable, ability:, url_options: { host: 'example.org' })
  end

  it 'narrows HTML peers while leaving API evidence and the general household lookup complete' do
    member = page.census_households.fetch(anchor).members.sole
    expect(member).to eq(peer)
    expect(member.has_attribute?(:notes)).to be(false)
    expect(member).to be_readonly
    expect(member.association(:person)).to be_loaded

    evidence = People::LoadCensusEvidence.call(records: person.census_records, readable:)
    expect(evidence.census_households.fetch(anchor).members.sole.notes).to eq('Full transcription')
    expect(anchor.fellows.sole.notes).to eq('Full transcription')
  end

  it 'counts a hidden second head for ambiguity without displaying that row' do
    create(:census1910_record, **household, line_number: 3, reviewed_at: nil, relation_to_head: 'Head')

    result = page.census_households.fetch(anchor)
    expect(result.fellows).to eq([peer])
    expect(result.members).to be_empty
    expect(result.head).to be_nil
  end
end
