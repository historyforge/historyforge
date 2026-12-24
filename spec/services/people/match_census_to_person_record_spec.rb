# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::MatchCensusToPersonRecord do
  let(:record) { create(:census1910_record, age: 30, occupation: 'Carpenter') }

  def candidate
    create(:person, first_name: record.first_name, last_name: record.last_name, sex: record.sex, birth_year: 1880)
  end

  it 'links the candidate with better Census evidence without creating a person' do
    weaker_match = candidate
    stronger_match = candidate
    create(:census1900_record, person: weaker_match, age: 20, occupation: 'Bookkeeper')
    create(:census1900_record, person: stronger_match, age: 20, occupation: 'Carpenter')

    outcome = nil
    expect { outcome = described_class.call(record:) }.not_to change(Person, :count)
    expect(outcome).to eq(:linked)
    expect(record.reload.person).to eq(stronger_match)
  end

  it 'leaves the Census row unlinked when equally scored people lack Census evidence' do
    2.times { candidate }

    outcome = nil
    expect { outcome = described_class.call(record:) }.not_to change(Person, :count)
    expect(outcome).to eq(:ambiguous)
    expect(record.reload.person_id).to be_nil
  end

  it 'keeps a link committed after the Census row was loaded' do
    existing = create(:person)
    Census1910Record.find(record.id).update!(person: existing)

    outcome = nil
    expect { outcome = described_class.call(record:) }.not_to change(Person, :count)
    expect(outcome).to be_nil
    expect(record.reload.person).to eq(existing)
  end
end
