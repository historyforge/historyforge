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

  it 'does not break a tie because the source and one candidate both lack a building link' do
    unhoused, housed = Array.new(2) { candidate }
    building = create(:building)
    create(:census1900_record, person: unhoused, age: 20, occupation: 'Carpenter')
    create(:census1900_record, person: housed, age: 20, occupation: 'Carpenter', locality: building.locality, building:)

    outcome = nil
    expect { outcome = described_class.call(record:) }.not_to change(Person, :count)
    expect(outcome).to eq(:ambiguous)
    expect(record.reload.person_id).to be_nil
  end

  it 'applies the five-year tolerance to the recorded birth year when no age was recorded' do
    row = create(:census1900_record, age: nil, birth_year: 1860)
    near, far = [1865, 1866].map do |birth_year|
      create(:person, first_name: row.first_name, last_name: row.last_name, sex: row.sex, birth_year:)
    end

    outcome = nil
    expect { outcome = described_class.call(record: row) }.not_to change(Person, :count)
    expect(outcome).to eq(:linked)
    expect(row.reload.person).to eq(near)
    expect(row.person).not_to eq(far)
  end

  it 'uses other evidence for an unknown age and treats a recorded age of zero as evidence' do
    row = create(:census1910_record, age: nil, age_months: nil, occupation: 'Carpenter')
    name = { first_name: row.first_name, last_name: row.last_name, sex: row.sex }
    adult = create(:person, **name, birth_year: 1880)
    newborn = create(:person, **name, birth_year: 1910)
    create(:census1900_record, person: adult, age: 20, occupation: 'Carpenter')

    outcome = nil
    expect { outcome = described_class.call(record: row) }.not_to change(Person, :count)
    expect(outcome).to eq(:linked)
    expect(row.reload.person).to eq(adult)

    infant = create(:census1910_record, **name, age: 0)
    expect { outcome = described_class.call(record: infant) }.not_to change(Person, :count)
    expect(outcome).to eq(:linked)
    expect(infant.reload.person).to eq(newborn)
  end

  it 'leaves equally supported candidates ambiguous when age was unrecorded' do
    row = create(:census1910_record, age: nil, age_months: nil)
    [1880, 1910].each do |birth_year|
      create(:person, first_name: row.first_name, last_name: row.last_name, sex: row.sex, birth_year:)
    end

    outcome = nil
    expect { outcome = described_class.call(record: row) }.not_to change(Person, :count)
    expect(outcome).to eq(:ambiguous)
    expect(row.reload.person_id).to be_nil
  end

  it 'generates a Person when no candidate exists and the source age is unknown' do
    row = create(:census1910_record, age: nil, age_months: nil)

    outcome = nil
    expect { outcome = described_class.call(record: row) }.to change(Person, :count).by(1)
    expect(outcome.status).to eq(:created)
    expect(row.reload.person).to eq(outcome.person)
    expect(outcome.person.birth_year).to be_nil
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
