# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::LikelyMatches::NameRarity do
  let(:locality) { create(:locality) }
  let(:record) do
    create(:census1920_record, locality:, first_name: 'Amarantha', middle_name: nil, last_name: 'Green')
  end

  def rarity(record: self.record)
    described_class.new(record:).call
  end

  it 'counts cleaned, case-folded exact names from stored variants once per person' do
    person = create(:person, first_name: 'Mary', last_name: 'Baker')
    2.times do
      create(:person_name, person:, first_name: 'Mary', middle_name: '  AMARANTHA.  ', last_name: 'GREEN')
    end
    4.times do
      create(:census1920_record, locality:, first_name: 'Amarantha', middle_name: nil, last_name: 'Green')
        .update_columns(person_id: person.id)
    end

    result = rarity

    expect(result.full_name_frequency).to eq(1)
    expect(result.evidence).to match(person.id => have_attributes(kind: :full_name, person_count: 1))
  end

  [2, 3].each do |frequency|
    it "gives full-name evidence to all #{frequency} exact matches" do
      matches = create_list(:person, frequency, first_name: 'Amarantha', last_name: 'Green')
      result = rarity

      expect(result.full_name_frequency).to eq(frequency)
      evidence = matches.to_h { |person| [person.id, have_attributes(kind: :full_name, person_count: frequency)] }
      expect(result.evidence).to match(evidence)
    end
  end

  it 'caps the full-name count and withholds evidence for a name common across localities' do
    other_locality = create(:locality)
    5.times do |index|
      person = create(:person, first_name: 'Amarantha', last_name: 'Green')
      create(:census1920_record, locality: index.zero? ? locality : other_locality,
                                first_name: 'Amarantha', middle_name: nil, last_name: 'Green')
        .update_columns(person_id: person.id)
    end

    result = rarity

    expect(result.full_name_frequency).to eq(4)
    expect(result.evidence).to be_empty
  end

  it 'uses whole middle names and keeps the given name and surname on the same stored variant' do
    entry = build(:census1920_record, first_name: 'Anna Marie', middle_name: '  Amarantha. ', last_name: 'GREEN')
    person = create(:person, first_name: 'Amarantha', last_name: 'Green')
    create(:person, first_name: 'Anna', last_name: 'Green')
    split = create(:person, first_name: 'Amarantha', last_name: 'Baker')
    create(:person_name, person: split, first_name: 'Clara', middle_name: nil, last_name: 'Green')

    result = rarity(record: entry)

    expect(result.full_name_frequency).to eq(1)
    expect(result.evidence).to match(person.id => have_attributes(kind: :full_name, person_count: 1))
  end

  it 'uses an exact uncommon given-name variant with a sufficiently similar different surname' do
    variant = create(:person, first_name: 'Mary', last_name: 'Baker')
    create(:person_name, person: variant, first_name: 'Mary', middle_name: 'Amarantha', last_name: 'Greene')
    create(:person, first_name: 'Amarantha', last_name: 'Baker')
    create(:person, first_name: 'Amaranta', last_name: 'Greene')

    result = rarity

    expect(result.full_name_frequency).to eq(0)
    expect(result.evidence).to match(variant.id => have_attributes(kind: :given_name, person_count: 2))
  end

  it 'withholds given-name evidence when four people share the given name across surnames' do
    %w[Greene Baker Clark Day].each do |surname|
      create(:person, first_name: 'Amarantha', last_name: surname)
    end

    result = rarity

    expect(result.full_name_frequency).to eq(0)
    expect(result.evidence).to be_empty
  end

  it 'uses an indexed surname when the given name is too short for a trigram' do
    entry = build(:census1920_record, first_name: 'Jo', middle_name: nil, last_name: 'Lindensward')
    person = create(:person, first_name: 'Jo', last_name: 'Lindensward')

    expect(rarity(record: entry)).to have_attributes(
      full_name_frequency: 1,
      evidence: match(person.id => have_attributes(kind: :full_name))
    )
  end

  it 'skips a lookup when neither name supplies a literal trigram' do
    entry = build(:census1920_record, first_name: 'Jo', middle_name: nil, last_name: 'Yu')
    create(:person, first_name: 'Jo', last_name: 'Yu')

    expect(rarity(record: entry)).to have_attributes(full_name_frequency: nil, evidence: {})
  end
end
