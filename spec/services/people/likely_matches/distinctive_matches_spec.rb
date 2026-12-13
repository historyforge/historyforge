# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::LikelyMatches, 'distinctive names' do
  let(:record) { create(:census1910_record, first_name: 'Euphrasia', last_name: 'Treman', sex: 'F', age: 30) }
  let(:readable) { ->(_appearance) { true } }

  before { create(:census1920_record) }

  def person(**attributes)
    defaults = { first_name: record.first_name, last_name: record.last_name, sex: record.sex,
                 birth_year: 1872, is_birth_year_estimated: true }
    create(:person, **defaults.merge(attributes))
  end

  def suggestions
    described_class.call(record:, readable:)
  end

  it 'uses the expanded window for an uncommon full name at both age limits' do
    six_year_gap = person(birth_year: 1886)
    fifteen_year_gap = person(birth_year: 1865)

    expect(described_class.call(record:)).to be_empty
    expect(suggestions).to contain_exactly(
      have_attributes(person: six_year_gap, birth_year_difference: 6, adaptive_age_match: true,
                      supporting_reasons: include('Uncommon full-name match')),
      have_attributes(person: fifteen_year_gap, birth_year_difference: 15, adaptive_age_match: true,
                      supporting_reasons: include('Uncommon full-name match'))
    )
  end

  it 'counts distinct people when measuring how common a full name is' do
    candidate = person
    %w[Anne Beth Claire].each do |middle_name|
      create(:person_name, person: candidate, first_name: record.first_name, last_name: record.last_name, middle_name:)
    end

    expect(suggestions.sole).to have_attributes(person: candidate, adaptive_age_match: true)

    3.times { person }

    expect(suggestions).to be_empty
  end

  it 'allows a near surname with the same uncommon given name for an eight-year gap' do
    record.update!(last_name: 'Green')
    candidate = person(last_name: 'Greene', birth_year: 1888)
    person(last_name: 'Greene', birth_year: 1889)
    person(last_name: 'Greene', birth_year: 1874, is_birth_year_estimated: false)

    expect(described_class.call(record:)).to be_empty
    expect(suggestions.sole).to have_attributes(person: candidate, birth_year_difference: 8, adaptive_age_match: true)
  end

  it 'allows an uncommon full name when the stored year is explicitly entered and the census is eight years off' do
    candidate = person(birth_year: 1872, is_birth_year_estimated: false)

    expect(suggestions.sole).to have_attributes(
      person: candidate, birth_year_difference: 8, adaptive_age_match: true,
      supporting_reasons: include('Uncommon full-name match')
    )
  end

  {
    'an explicitly entered birth year with more than an eight-year gap' => { birth_year: 1871, is_birth_year_estimated: false },
    'an age gap over fifteen years' => { birth_year: 1864 },
    'a death before the source census' => { death_year: 1909 },
    'a different sex' => { sex: 'M' }
  }.each do |description, attributes|
    it "excludes #{description} even for an uncommon full name" do
      person(**attributes)

      expect(suggestions).to be_empty
    end
  end

  it "excludes estimated births after the source census even within the uncommon name's age window" do
    record.update!(age: 3)
    person(birth_year: 1913)

    expect(suggestions).to be_empty
  end

  it 'ranks the conventional age match ahead of an otherwise equivalent adaptive match' do
    adaptive_candidate = person
    conventional_candidate = person(birth_year: 1885)

    expect(suggestions).to match([
      have_attributes(person: conventional_candidate, adaptive_age_match: false),
      have_attributes(person: adaptive_candidate, adaptive_age_match: true)
    ])
  end

  it 'keeps an ordinary nickname inside the conventional age window' do
    record.update!(first_name: 'Burton', sex: 'M')
    nearby = person(first_name: 'John', middle_name: 'Bert', birth_year: 1885)
    person(first_name: 'John', middle_name: 'Bert')

    expect(suggestions.sole).to have_attributes(person: nearby, reason: 'Known nickname and same surname')
  end

  it 'leaves the source row, candidate, and stored names unchanged' do
    candidate = person
    rows = [record, candidate, *candidate.names]
    snapshot = rows.map { |row| row.reload.attributes }
    name_count = PersonName.count

    expect(suggestions.sole).to have_attributes(person: candidate, adaptive_age_match: true)
    expect(rows.map { |row| row.reload.attributes }).to eq(snapshot)
    expect(PersonName.count).to eq(name_count)
  end

  it 'excludes a rarity-only suggestion with a visible conflicting age in a different locality in the same census' do
    candidate = person
    other_appearance = create(:census1910_record, age: 38, relation_to_head: 'Boarder')
    other_appearance.update_column(:person_id, candidate.id)
    matcher = described_class.new(record:)

    expect(matcher.call(readable:)).to be_empty
    expect(matcher.exclusion_reason(person: candidate, suggestions: [])).to eq(:conflicting_same_census_appearance)

    visible = ->(appearance) { appearance != other_appearance }
    expect(matcher.call(readable: visible).sole).to have_attributes(person: candidate, existing_appearances: [])
  end

  it 'keeps a different-locality appearance with a compatible age eligible' do
    candidate = person
    other_appearance = create(:census1910_record, age: 31)
    other_appearance.update_column(:person_id, candidate.id)

    expect(suggestions.sole).to have_attributes(person: candidate, existing_appearances: [other_appearance])
  end

  it 'keeps a candidate with a census appearance in another locality in a different year' do
    candidate = person
    create(:census1920_record, age: 48).update_column(:person_id, candidate.id)

    expect(suggestions.sole).to have_attributes(person: candidate, existing_appearances: [])
  end

  context 'when the source row shares a surname with a spouse' do
    let(:locality) { create(:locality) }
    let(:record) do
      create(:census1920_record, locality:, first_name: 'Euphrasia', last_name: 'Treman', sex: 'F', age: 40,
                                 relation_to_head: 'Wife', family_id: '10', dwelling_number: '12')
    end
    let!(:spouse) do
      create(:census1920_record, locality:, first_name: 'Arthur', last_name: 'Treman', sex: 'M',
                                 relation_to_head: 'Head', family_id: '10', dwelling_number: '12')
    end
    let(:candidate) { person }

    def candidate_appearance(age: 38, role: 'Daughter', marital_status: 'S')
      create(:census1910_record, first_name: 'Euphrasia', last_name: 'Treman', sex: 'F', age:,
                                relation_to_head: role, marital_status:)
        .update_column(:person_id, candidate.id)
    end

    it 'requires more than a shared surname recorded only in a child role to widen the age window' do
      candidate_appearance
      matcher = described_class.new(record:)

      expect(matcher.call(readable:)).to be_empty
      expect(matcher.exclusion_reason(person: candidate, suggestions: [])).to eq(:surname_context_needs_corroboration)
    end

    it 'keeps the candidate when another appearance corroborates the source age' do
      candidate_appearance
      candidate_appearance(age: 30)

      expect(suggestions.sole).to have_attributes(person: candidate, adaptive_age_match: true)
    end

    it 'keeps the candidate when the surname is also recorded outside a child role' do
      candidate_appearance
      candidate_appearance(age: 39, role: 'Lodger')

      expect(suggestions.sole).to have_attributes(person: candidate, adaptive_age_match: true)
    end

    it 'does not assume the surname of a daughter with no recorded marital status is a birth surname' do
      candidate_appearance(marital_status: nil)

      expect(suggestions.sole).to have_attributes(person: candidate, adaptive_age_match: true)
    end

    it 'does not infer the source surname context from an unreadable spouse' do
      candidate_appearance
      visible = ->(appearance) { appearance != spouse }

      expect(described_class.call(record:, readable: visible).sole).to have_attributes(person: candidate)
    end
  end
end
