# == Schema Information
#
# Table name: people
#
#  id                      :integer          not null, primary key
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  last_name               :string
#  first_name              :string
#  middle_name             :string
#  sex                     :string(12)
#  race                    :string
#  name_prefix             :string
#  name_suffix             :string
#  searchable_name         :text
#  birth_year              :integer
#  is_birth_year_estimated :boolean          default(TRUE)
#  pob                     :string
#  is_pob_estimated        :boolean          default(TRUE)
#  notes                   :text
#  description             :text
#  sortable_name           :string
#  death_year              :integer
#  is_death_year_estimated :boolean          default(FALSE)
#  ever_enslaved           :boolean          default(FALSE)
#  created_by_id           :bigint
#
# Indexes
#
#  index_people_on_created_by_id  (created_by_id)
#  people_name_trgm               (searchable_name gist_trgm_ops) USING gist
#

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Person do
  context 'when creating a record' do
    it 'persists a primary name with all of the name parts' do
      person = Person.create!(first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh',
                              name_prefix: 'Dr', name_suffix: 'Jr', sex: 'F')
      primary_name = person.reload.names.sole

      expect(primary_name).to have_attributes(is_primary: true, first_name: 'Sophie', middle_name: 'June',
                                             last_name: 'Marsh', name_prefix: 'Dr', name_suffix: 'Jr')
      expect(person.variant_names).to be_empty
    end

    it 'preserves missing optional name parts in the primary name' do
      person = create(:person, first_name: 'Sophie', last_name: 'Marsh')
      primary_name = person.names.reload.sole

      expect(primary_name).to have_attributes(is_primary: true, name: 'Sophie Marsh',
                                             middle_name: nil, name_prefix: nil, name_suffix: nil)
      expect(person.reload.variant_names).to be_empty
    end

    it 'assigns default values to boolean fields' do
      person = Person.new
      expect(person.ever_enslaved).to be false
      expect(person.is_birth_year_estimated).to be true
      expect(person.is_pob_estimated).to be true
    end
  end

  describe '#estimated_birth_year' do
    it 'preserves an exact birth year' do
      person = build(:person, birth_year: 1872, is_birth_year_estimated: false,
                              census1900_records: [build(:census1900_record, age: 25)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'estimates from a single census age' do
      person = build(:person, census1900_records: [build(:census1900_record, age: 28)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'uses a valid adult age when the census birth year disagrees' do
      person = build(:person, census1900_records: [build(:census1900_record, age: 28, birth_year: 1870)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'returns the shared estimate when census ages agree' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: 28)],
                     census1910_records: [build(:census1910_record, age: 38)],
                     census1920_records: [build(:census1920_record, age: 48)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'returns the median when census ages differ modestly' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: 27)],
                     census1910_records: [build(:census1910_record, age: 37)],
                     census1920_records: [build(:census1920_record, age: 50)])

      expect(person.estimated_birth_year).to eq(1873)
    end

    it 'returns the median when one usable age implies a much earlier birth year' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: 29)],
                     census1910_records: [build(:census1910_record, age: 80)],
                     census1920_records: [build(:census1920_record, age: 47)],
                     census1930_records: [build(:census1930_record, age: 58)],
                     census1940_records: [build(:census1940_record, age: 66)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'rounds down the midpoint of the two middle years for an even number of estimates' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: 28)],
                     census1910_records: [build(:census1910_record, age: 39)],
                     census1920_records: [build(:census1920_record, age: 45)],
                     census1930_records: [build(:census1930_record, age: 51)])

      expect(person.estimated_birth_year).to eq(1873)
    end

    it 'uses only the records with usable evidence when some census ages are missing or invalid' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: nil)],
                     census1910_records: [build(:census1910_record, age: 999)],
                     census1920_records: [build(:census1920_record, age: -1)],
                     census1930_records: [build(:census1930_record, age: 121)],
                     census1940_records: [build(:census1940_record, age: 68)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    it 'returns nil without any attached census records' do
      expect(build(:person).estimated_birth_year).to be_nil
    end

    it 'returns nil for attached records with no usable observations' do
      person = build(:person,
                     census1900_records: [build(:census1900_record, age: nil)],
                     census1910_records: [build(:census1910_record, age: 999)],
                     census1920_records: [build(:census1920_record, age: -1)],
                     census1930_records: [build(:census1930_record, age: 121)],
                     census1940_records: [build(:census1940_record, age: 'unknown')])

      expect(person.estimated_birth_year).to be_nil
    end

    it 'uses the census year when the recorded age is zero and there is no other evidence' do
      person = build(:person, census1900_records: [build(:census1900_record, age: 0)])

      expect(person.estimated_birth_year).to eq(1900)
    end

    it 'uses the recorded birth year when the census age is missing' do
      person = build(:person, census1900_records: [build(:census1900_record, age: nil, birth_year: 1872)])

      expect(person.estimated_birth_year).to eq(1872)
    end

    { 'blank' => nil, 'unknown' => 999 }.each do |description, age|
      it "excludes a 1900 birth month alone when the age is #{description}" do
        person = build(:person, census1900_records: [build(:census1900_record, age:, birth_month: 8)])

        expect(person.estimated_birth_year).to be_nil
      end
    end

    it 'uses the 1900 birth month for a recorded age of zero' do
      person = build(:person, census1900_records: [build(:census1900_record, age: 0, birth_month: 8)])

      expect(person.estimated_birth_year).to eq(1899)
    end

    it 'uses the 1900 birth month when a fractional age establishes infancy' do
      person = build(:person, census1900_records: [build(:census1900_record, age: nil, age_months: 10, birth_month: 8)])

      expect(person.estimated_birth_year).to eq(1899)
    end

    it 'uses an infant age in months when the recorded age in years is unknown' do
      person = build(:person, census1910_records: [build(:census1910_record, age: 999, age_months: 7)])

      expect(person.estimated_birth_year).to eq(1909)
    end
  end

  describe '#age_in_year' do
    context 'with a birth year' do
      let(:person) { build(:person, birth_year: 1872, is_birth_year_estimated: false) }

      it 'calculates the age based on the birth year' do
        expect(person.age_in_year(1900)).to eq(28)
      end
    end

    context 'without a birth year' do
      let(:person) { build(:person, census1900_records: [build(:census1900_record, birth_year: 1872, age: 28)]) }

      it 'calculates the age based on the birth year of the census record' do
        expect(person.age_in_year(1900)).to eq(28)
      end
    end

    context 'without a birth year and age of 999' do
      let(:person) { build(:person, census1900_records: [build(:census1900_record, age: 999)]) }

      it 'calculates the age based on the birth year of the census record' do
        expect(person.age_in_year(1900)).to eq('Un.')
      end
    end

    context 'when the person is a baby' do
      let(:person) { build(:person, census1900_records: [build(:census1900_record, birth_year: 1900, age: 0)]) }

      it 'calculates the age based on the birth year of the census record' do
        expect(person.age_in_year(1900)).to eq(0)
      end
    end
  end

  describe '#similar_in_age?' do
    let(:person) { build(:person, birth_year: 1872) }

    it 'distinguishes missing age from a recorded zero' do
      expect(person.similar_in_age?(1900, nil)).to be(true)
      expect(person.similar_in_age?(1900, 0)).to be(false)
    end

    context 'when the person has no age' do
      let(:person) { build(:person, birth_year: nil) }

      it 'returns true' do
        expect(person.similar_in_age?(1900, 90)).to be true
      end
    end

    context 'when same age' do
      it 'returns true' do
        expect(person.similar_in_age?(1900, 28)).to be true
      end
    end

    context 'when a year apart' do
      it 'returns true' do
        expect(person.similar_in_age?(1900, 27)).to be true
      end
    end

    context 'when 2 years apart' do
      it 'returns true' do
        expect(person.similar_in_age?(1900, 26)).to be true
      end
    end

    context 'when 6 years apart' do
      it 'returns false' do
        expect(person.similar_in_age?(1900, 20)).to be false
      end
    end
  end

  describe '#census_records' do
    let(:person) { build(:person, census1900_records: [record]) }
    let(:record) { build(:census1900_record, birth_year: 1876, age: 25) }

    it 'returns the census record from 1900' do
      expect(person.census_records).to eq([record])
    end

    it 'includes a row added through the year association after the appearances were read' do
      person = Person.create!(first_name: 'Sophie', last_name: 'Marsh', sex: 'F')
      row = create(:census1910_record)
      expect(person.census_records).to be_empty

      person.census1910_records << row

      expect(person.census_records).to eq([row])
      expect(row.reload.person_id).to eq(person.id)
    end

    it 'reloads the year associations after a row moves to another person' do
      source = Person.create!(first_name: 'Sophie', last_name: 'Marsh', sex: 'F')
      target = Person.create!(first_name: 'Martha', last_name: 'Hart', sex: 'F')
      row = create(:census1910_record, person: source)
      expect(source.census_records).to eq([row])
      expect(target.census_records).to be_empty

      row.update!(person: target)

      expect(source.reload.census_records).to be_empty
      expect(target.reload.census_records).to eq([row])
    end

    it 'uses preloaded year associations without querying again' do
      person = Person.create!(first_name: 'Sophie', last_name: 'Marsh', sex: 'F')
      earlier = create(:census1900_record, person:)
      later = create(:census1910_record, person:)
      preloaded = Person.with_census_records.find(person.id)
      queries = []
      capture = ->(event) { queries << event.payload.fetch(:sql) }

      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        expect(preloaded.census_records).to eq([earlier, later])
        expect(preloaded.census_records).to eq([earlier, later])
      end
      expect(queries).to be_empty
    end
  end

  describe '#variant_names' do
    it 'includes a new name added through the association after variants were read' do
      person = Person.create!(first_name: 'Sophie', last_name: 'Marsh', sex: 'F')
      expect(person.variant_names).to be_empty

      alias_name = person.names.create!(first_name: 'Sophia', last_name: 'Marsh')

      expect(person.variant_names).to eq([alias_name])
    end
  end

  describe 'preferred and variant name persistence' do
    let(:person) { create(:person, first_name: 'Blanche', middle_name: 'Elnora', last_name: 'Stillwell', sex: 'F') }

    it 'hides all equivalent legacy rows and displays each true variant once without consulting primary flags' do
      preferred = person.names.sole
      preferred.update!(middle_name: nil, is_primary: false)
      person.names.create!(first_name: 'Blanche', last_name: 'Stillwell', name_prefix: 'Dr', name_suffix: 'Jr')
      person.names.create!(first_name: 'Blanche Elnora', last_name: 'Stillwell')
      variant = person.names.create!(first_name: 'Blanch', last_name: 'Stilwell', middle_name: 'Elinor', is_primary: true)
      person.names.create!(first_name: 'Blanch', last_name: 'Stilwell')

      expect(person.reload.variant_names).to eq([variant])

      expect { person.update!(notes: 'Review the census entry') }.not_to(
        change { person.names.reload.pluck(:searchable_name) }
      )
      expect(preferred.reload.searchable_name).to eq('Blanche Stillwell')
    end

    it 'updates a matching shortened row on preferred edits and clears removed name parts' do
      index = person.names.sole
      index.update!(middle_name: nil)
      person.update!(name_prefix: 'Dr', middle_name: 'E', name_suffix: 'Jr')
      expect(person.names.reload.sole).to eq(index)
      expect(index.reload.searchable_name).to eq('Dr Blanche E Stillwell Jr')

      person.update!(middle_name: nil, name_prefix: nil, name_suffix: nil)
      expect(person.names.reload.sole).to eq(index)
      expect(index.reload).to have_attributes(searchable_name: 'Blanche Stillwell',
                                              middle_name: nil, name_prefix: nil, name_suffix: nil)
    end

    it 'promotes the existing searchable variant and keeps genuine former name evidence' do
      original = person.names.sole
      variant = person.names.create!(first_name: 'Blanch', last_name: 'Stilwell', name_suffix: 'Jr')

      person.update!(first_name: 'Blanch', last_name: 'Stilwell', middle_name: 'Elinor', name_suffix: nil)

      expect(variant.reload.searchable_name).to eq('Blanch Elinor Stilwell')
      expect(person.reload.variant_names).to eq([original])
      expect(original.reload.searchable_name).to eq('Blanche Elnora Stillwell')
    end

    it 'indexes a changed preferred name even when its matching variant is removed in the same save' do
      variant = person.names.create!(first_name: 'Blanche', last_name: 'Stilwell')

      person.update!(last_name: 'Stilwell', names_attributes: [{ id: variant.id, _destroy: '1' }])

      expect(person.reload.names.map(&:searchable_name)).to contain_exactly('Blanche Elnora Stillwell', 'Blanche Elnora Stilwell')
      expect(person.names).not_to include(variant)
    end

    it 'rejects a submitted variant matching the preferred first and last name' do
      expect(person.update(names_attributes: [
        { first_name: ' Blanche ', middle_name: 'A', last_name: 'Stillwell', name_suffix: 'Jr' }
      ])).to be(false)

      expect(person.errors.full_messages).to include(a_string_matching(/same first and last name/))
      expect(person.reload.names.size).to eq(1)
    end

    it 'rejects a submitted edit moving a variant to an existing first and last name' do
      original = person.names.create!(first_name: 'Blanch', last_name: 'Stilwell')
      person.names.create!(first_name: 'Blanch', last_name: 'Stillwell')

      expect(person.update(names_attributes: [
        { id: original.id, first_name: 'Blanch', last_name: 'Stillwell' }
      ])).to be(false)

      expect(person.errors.full_messages).to include(a_string_matching(/same first and last name/))
      expect(original.reload.last_name).to eq('Stilwell')
    end
  end

  describe '#add_name_from' do
    subject { create(:person) }

    context 'when the person already has the name' do
      let(:person) { create(:person) }
      let(:primary_name) { person.primary_name }
      let(:record) { create(:census1900_record, birth_year: 1876, age: 25, first_name: person.first_name, middle_name: person.middle_name, last_name: person.last_name) }

      it 'does not duplicate the name on the person record' do
        person.add_name_from(record)
        expect(person.names.length).to eq(1)
        name = person.names.first.name
        expect(name).to eq([record.first_name, record.last_name].join(' '))
      end
    end

    context 'when the person does not have the name yet' do
      let(:person) { create(:person, first_name: 'Robert', last_name: 'Kibbee') }
      let(:record) { create(:census1900_record, birth_year: 1876, age: 25, first_name: 'Bob', last_name: 'Kibbee') }

      before { person.add_name_from(record) }

      it 'adds the name to the person record' do
        expect(person.names.length).to eq(2)
        name = person.names.last.name
        expect(name).to eq([record.first_name, record.last_name].join(' '))
      end
    end
  end

  describe '#add_locality_from' do
    context 'when the person does not have the location yet' do
      let(:locality) { create(:locality) }
      let(:record) { create(:census1900_record, birth_year: 1876, age: 25, locality:) }
      let(:person) { create(:person, localities: []) }

      before { person.add_locality_from(record) }

      it 'adds the locality to the person record' do
        expect(person.localities.length).to eq(1)
        expect(person.locality_ids).to contain_exactly(record.locality_id)
      end
    end
  end
end
