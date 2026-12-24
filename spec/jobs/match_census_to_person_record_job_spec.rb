# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MatchCensusToPersonRecordJob do
  it 'links the probable match without creating another person' do
    row = create(:census1910_record, age: 30)
    person = create(:person, first_name: row.first_name, last_name: row.last_name, sex: row.sex, birth_year: 1880)
    create(:census1900_record, person:, age: 20)

    expect { described_class.perform_now(1910, row.id) }.not_to change(Person, :count)
    expect(row.reload.person).to eq(person)
  end

  it 'generates a person for an unmatched row and retains the link on retry' do
    row = create(:census1910_record)

    expect { described_class.perform_now(1910, row.id) }.to change(Person, :count).by(1)
    person = row.reload.person
    expect(person).to have_attributes(first_name: row.first_name, last_name: row.last_name)

    expect { described_class.perform_now(1910, row.id) }.not_to change(Person, :count)
    expect(row.reload.person).to eq(person)
  end

  it 'leaves the census row unlinked when equally scored people lack census evidence' do
    row = create(:census1910_record, age: 30)
    2.times do
      create(:person, first_name: row.first_name, last_name: row.last_name, sex: row.sex, birth_year: 1880)
    end

    outcome = nil
    expect { outcome = described_class.perform_now(1910, row.id) }.not_to change(Person, :count)
    expect(outcome).to eq(:ambiguous)
    expect(row.reload.person_id).to be_nil
  end
end
