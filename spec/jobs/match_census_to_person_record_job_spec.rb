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

  it 'uses recorded occupation to resolve an 1860 job with two linked 1850 candidates' do
    row = early_row(1860, age: 30, occupation: 'Carpenter')
    weaker_match, stronger_match = Array.new(2) do
      create(:person, first_name: row.first_name, last_name: row.last_name, sex: row.sex, birth_year: 1830)
    end
    early_row(1850, person: weaker_match, age: 20, occupation: 'Bookkeeper')
    early_row(1850, person: stronger_match, age: 20, occupation: 'Carpenter')

    expect { described_class.perform_later(1860, row.id) }.not_to change(Person, :count)
    expect(row.reload.person).to eq(stronger_match)
  end

  it 'generates a person for an unmatched row and retains the link on retry' do
    row = create(:census1910_record)

    expect { described_class.perform_now(1910, row.id) }.to change(Person, :count).by(1)
    person = row.reload.person
    expect(person).to have_attributes(first_name: row.first_name, last_name: row.last_name)

    expect { described_class.perform_now(1910, row.id) }.not_to change(Person, :count)
    expect(row.reload.person).to eq(person)
  end

  def early_row(year, **attributes)
    attributes[:post_office] = 'Ithaca' if year == 1860
    create(:"census#{year}_record", locality: create(:locality), first_name: 'Martha', last_name: 'Davis',
                                    sex: 'F', race: 'W', family_id: '1', page_number: 1, line_number: 1,
                                    county: 'Tompkins', state: 'New York', **attributes)
  end
end
