# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::LikelyMatches::HouseholdMatches do
  let(:locality) { create(:locality) }
  let(:anchor) { create(:person, first_name: 'Orville', last_name: 'Howland', sex: 'M') }
  let(:record) { row(1870, first_name: 'Evretta', age: 24) }
  let(:candidate) { create(:person, first_name: 'Everetta', last_name: 'Howland', sex: 'F', birth_year: 1838) }
  let(:readable) { ->(_record) { true } }

  def row(year, person: nil, **attrs)
    @line = (@line || 0) + 1
    details = { locality:, first_name: 'Everetta', last_name: 'Howland', sex: 'F', age: 42, pob: 'New York',
                page_number: 3, line_number: @line, dwelling_number: '20', family_id: '25' }
    details[:post_office] = 'Ithaca' if year == 1870
    details.merge!(page_side: 'A', enum_dist: '1', relation_to_head: 'Wife') if year >= 1880
    create(:"census#{year}_record", **details.merge(attrs)).tap do |appearance|
      appearance.update_columns(person_id: person.id) if person
    end
  end

  def connect(member = anchor, later: {})
    row(1870, person: member, sex: member.sex, first_name: member.first_name, age: 40)
    row(1880, person: member, sex: member.sex, first_name: member.first_name, relation_to_head: 'Head', **later)
  end

  def suggestions
    People::LikelyMatches.call(record:, readable:)
  end

  it 'finds Evretta through the linked head despite an eight-year age discrepancy, alongside conventional matches' do
    other = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1846)
    linked_head = connect
    appearance = row(1880, person: candidate)
    expect(People::LikelyMatches.call(record:).map(&:person)).to eq([other])

    results = suggestions
    expect(results.map(&:person)).to eq([other, candidate])
    expect(results.last).to be_household_only
    expect(results.last.household_evidence).to have_attributes(
      connections: [have_attributes(anchor: linked_head, appearance:)],
      reasons: include('Similar given or middle name and same surname')
    )
    expect(results.last.birth_year_difference).to eq(8)
  end

  it 'deduplicates both suggestion sources and counts two distinct anchors despite repeated appearances' do
    candidate.update!(birth_year: 1846)
    head = connect
    child = create(:person, first_name: 'Edward', last_name: 'Howland', sex: 'M')
    child_appearance = connect(child, later: { relation_to_head: 'Son' })
    row(1880, person: child, first_name: 'Eddie', sex: 'M', relation_to_head: 'Son')
    appearance = row(1880, person: candidate, age: 34)
    row(1880, person: candidate, first_name: 'Etta', age: 34)

    results = suggestions
    expect(results.map(&:person)).to eq([candidate])
    expect(results.first).not_to be_household_only
    expect(results.first.household_evidence.connections.map(&:anchor)).to eq([head, child_appearance])
    expect(results.first.household_evidence.connections.map(&:appearance)).to all(eq(appearance))
  end

  it 'ranks a spelling variant with two independent household links above exact names even outside the name shortlist' do
    candidate.update!(birth_year: 1846)
    exact_matches = 2.times.map do
      create(:person, first_name: 'Evretta', middle_name: nil, last_name: 'Howland', sex: 'F', birth_year: 1846)
    end
    connect
    row(1880, person: candidate, age: 34)
    stub_const('People::LikelyMatches::RankCandidates::MAX_SUGGESTIONS', 2)

    expect(suggestions.map(&:person)).to eq(exact_matches)

    child = create(:person, first_name: 'Edward', last_name: 'Howland', sex: 'M')
    connect(child, later: { relation_to_head: 'Son' })
    results = People::LikelyMatches.call(record: record.class.find(record.id), readable:)
    expect(results.map(&:person)).to eq([candidate, exact_matches.first])
    expect(results.first.household_evidence.connections.size).to eq(2)
  end

  it 'does not reward repeated paths through one member as if they were independent' do
    candidate.update!(birth_year: 1846)
    exact = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1846)
    connect
    row(1880, person: anchor, first_name: 'Orville', sex: 'M', age: 50, relation_to_head: 'Husband')
    row(1880, person: candidate, age: 34)
    row(1880, person: candidate, first_name: 'Etta', age: 34)

    expect(suggestions.map(&:person)).to eq([exact, candidate])
    expect(suggestions.last.household_evidence.connections.size).to eq(1)
  end

  it 'ranks missing age evidence ahead of a conflicting birth year with equivalent names and household links' do
    connect
    row(1880, person: candidate)
    unknown_age = create(:person, first_name: 'Everetta', last_name: 'Howland', sex: 'F', birth_year: nil)
    row(1880, person: unknown_age, age: nil)

    results = suggestions
    expect(results.map(&:person)).to eq([unknown_age, candidate])
    expect(results.first.birth_year_difference).to be_nil
    expect(results.last.birth_year_difference).to eq(8)
  end

  it 'lowers the rank for a readable target-year appearance and keeps it eligible' do
    earlier, later = 2.times.map do
      create(:person, first_name: 'Evretta', middle_name: nil, last_name: 'Howland', sex: 'F', birth_year: 1846)
    end
    row(1880)
    already_linked = row(1870, person: earlier, family_id: '30')

    expect(suggestions.map(&:person)).to eq([later, earlier])
    expect(suggestions.last.existing_appearances).to eq([already_linked])

    allow(self).to receive(:readable).and_return(->(appearance) { appearance != already_linked })
    expect(suggestions.map(&:person)).to eq([earlier, later])
    expect(suggestions.first.existing_appearances).to be_empty
  end

  it 'does not boost a rare name over household evidence when a visible same-year appearance conflicts' do
    connect
    candidate.update!(birth_year: 1840)
    row(1880, person: candidate, first_name: 'Evretta', age: 40)
    lookalike = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1843)
    same_year = row(1870, person: lookalike, first_name: 'Evretta', family_id: '30', age: 27)

    expect(suggestions.map(&:person)).to eq([candidate, lookalike])
    expect(suggestions.last).to have_attributes(name_rarity: be_present, existing_appearances: [same_year])
  end

  it 'batches connected household lookups for distinct households in the same year' do
    connect
    row(1880, person: candidate)
    second_anchor = create(:person, first_name: 'Edward', last_name: 'Howland', sex: 'M')
    connect(second_anchor, later: { dwelling_number: '21', family_id: '26' })
    row(1880, person: candidate, dwelling_number: '21', family_id: '26')
    target = record
    census_queries = []
    observer = ->(*args) do
      payload = args.last
      census_queries << payload[:sql] if payload[:name] == 'Census1880Record Load'
    end

    matches = ActiveSupport::Notifications.subscribed(observer, 'sql.active_record') do
      described_class.new(record: target, readable:, birth_year: 1846).call
    end

    expect(matches.sole.evidence.connections.size).to eq(2)
    expect(census_queries.size).to eq(2) # One for anchor appearances and one for both households.
  end

  it 'allows a changed surname and recognizes a new household role' do
    entry = row(1880, first_name: 'Evretta', age: 20, relation_to_head: 'Daughter')
    row(1880, person: anchor, first_name: 'Orville', sex: 'M', age: 50, relation_to_head: 'Head')
    row(1900, person: anchor, first_name: 'Orville', sex: 'M', relation_to_head: 'Father')
    married = create(:person, first_name: 'Evretta', last_name: 'Van Kirk', sex: 'F', birth_year: 1860)
    row(1900, person: married, first_name: 'Evretta', last_name: 'Van Kirk', age: 40, relation_to_head: 'Head')

    result = People::LikelyMatches.call(record: entry, readable:).sole
    expect(result.person).to eq(married)
    expect(result.household_evidence).to have_attributes(
      surname_differs: true, reasons: include('Matching given or middle name or nickname')
    )
  end

  it 'uses stored variant middle names and nicknames' do
    connect
    person = create(:person, first_name: 'Augusta', last_name: 'Howland', sex: 'F', birth_year: 1838)
    create(:person_name, person:, first_name: 'Augusta', middle_name: 'Elizabeth', last_name: 'Howland')
    row(1880, person:, first_name: 'Augusta')
    entry = row(1870, first_name: 'Lizzie', age: 24)

    result = People::LikelyMatches.call(record: entry, readable:).sole
    expect(result.person).to eq(person)
    expect(result.household_evidence.reasons).to include('Known nickname and same surname')
  end

  it 'requires corroboration for weak names and does not suggest unrelated boarders, wrong-sex residents or the anchors' do
    connect
    row(1880, person: candidate)
    boarder = create(:person, first_name: 'Martha', last_name: 'Howland', sex: 'F', birth_year: 1846)
    row(1880, person: boarder, first_name: 'Martha', age: 34, relation_to_head: 'Boarder')
    wrong_sex = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'M', birth_year: 1846)
    row(1880, person: wrong_sex, first_name: 'Evretta', sex: 'M', age: 34, relation_to_head: 'Boarder')

    expect(suggestions.select(&:household_only?).map(&:person)).to eq([candidate])
  end

  it 'has no household suggestions when nobody in the target household is linked' do
    row(1870, first_name: 'Orville')
    row(1880, person: candidate)

    expect(suggestions).to be_empty
  end

  it 'has no household suggestions when the connected household contains no other linked identity' do
    connect
    row(1880)

    expect(suggestions).to be_empty
  end

  it 'does not cross an ambiguous household boundary, even if its second head is unreadable' do
    connect
    row(1880, person: candidate)
    forbidden_head = row(1880, first_name: 'Martha', relation_to_head: 'Head')
    allow(self).to receive(:readable).and_return(->(appearance) { appearance != forbidden_head })

    expect(suggestions).to be_empty
  end

  it 'does not infer a household from missing identifiers or another locality' do
    connect
    row(1880, person: candidate, locality: create(:locality))
    expect(suggestions).to be_empty

    row(1880, person: candidate)
    record.update_columns(family_id: nil)
    expect(suggestions).to be_empty
  end

  it 'requires readable rows at each step of a household path' do
    head = connect
    appearance = row(1880, person: candidate)
    original_fellow = record.fellows.sole

    [original_fellow, head, appearance].each do |forbidden|
      allow(self).to receive(:readable).and_return(->(row) { row != forbidden })
      expect(suggestions).to be_empty
    end
  end

  it 'keeps the candidate eligible with an existing target-year appearance and makes no writes' do
    connect
    row(1880, person: candidate)
    existing = row(1870, person: candidate, family_id: '30')
    records = [record, candidate, existing]
    snapshots = records.map { |row| row.reload.attributes }
    person_names = PersonName.count

    expect(suggestions.sole).to have_attributes(person: candidate, existing_appearances: [existing])
    expect(records.map { |row| row.reload.attributes }).to eq(snapshots)
    expect(PersonName.count).to eq(person_names)
  end

  it 'does not follow a second household connection from a discovered candidate' do
    connect
    row(1880, person: candidate)
    row(1900, person: candidate, relation_to_head: 'Head')
    indirect = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1825)
    row(1900, person: indirect, first_name: 'Evretta', age: 75)

    expect(suggestions.map(&:person)).to eq([candidate])
  end

  it 'keeps one suggestion when an uncommon match also has household or conventional support' do
    connect
    exact = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1838)
    row(1880, person: exact, first_name: 'Evretta')

    expect(suggestions.sole).to have_attributes(
      person: exact, adaptive_age_match: true, household_evidence: be_present,
      supporting_reasons: include('Uncommon full-name match')
    )

    exact.update!(birth_year: 1846)
    expect(suggestions.sole).to have_attributes(
      person: exact, adaptive_age_match: false, household_evidence: be_present, name_rarity: be_present,
      reason: 'Same given or middle name and surname'
    )
  end

  it 'retains an independently supported household candidate with conflicting same-census evidence' do
    connect
    exact = create(:person, first_name: 'Evretta', last_name: 'Howland', sex: 'F', birth_year: 1838)
    row(1880, person: exact, first_name: 'Evretta')
    other_appearance = row(1870, person: exact, locality: create(:locality), first_name: 'Evretta', age: 32)

    expect(suggestions.sole).to have_attributes(
      person: exact, household_evidence: be_present, existing_appearances: [other_appearance]
    )
  end

  it 'skips oversized households and caps the ranked results in stable order' do
    connect
    people = 12.times.map do
      create(:person, first_name: 'Everetta', middle_name: nil, last_name: 'Howland', sex: 'F', birth_year: 1838)
    end
    people.each_with_index { |person, i| row(1880, person:, first_name: "Everetta #{i}") }

    stub_const('People::LikelyMatches::RankCandidates::MAX_SUGGESTIONS', 10)
    expect(suggestions.map(&:person)).to eq(people.first(10))

    stub_const('People::LikelyMatches::HouseholdMatches::MAX_HOUSEHOLD_SIZE', 12)
    expect(suggestions).to be_empty
  end
end
