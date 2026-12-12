# frozen_string_literal: true

require 'rails_helper'

RSpec.describe People::MatchingDiagnostic do
  def report(**options)
    output = StringIO.new
    summary = described_class.new(sample_size: 5000, seed: 42, **options).write(CSV.new(output))
    [summary, CSV.parse(output.string, headers: true)]
  end

  it 'reports current suggestions, exclusion reasons, and household evidence for the same saved sample' do
    person = create(:person, first_name: 'Wilson', last_name: 'Pemberton', sex: 'M', birth_year: 1880)
    older_person = create(:person, first_name: 'Abraham', last_name: 'Pemberton', sex: 'M', birth_year: 1850)
    surname_only = create(:person, first_name: 'Zebulon', last_name: 'Pemberton', sex: 'M', birth_year: 1880)
    record = create(:census1910_record, first_name: 'Wilson', last_name: 'Pemberton', sex: 'M', age: 30)
    fellow = create(:census1910_record, first_name: 'Abraham', last_name: 'Pemberton', sex: 'M', age: 30,
                    locality: record.locality, family_id: record.family_id, enum_dist: record.enum_dist,
                    dwelling_number: record.dwelling_number)
    suppressed = create(:census1910_record, first_name: 'Wilson', last_name: 'Pemberton', sex: 'M', age: 30)
    # Link without importing the census names and ages into the target people.
    record.update_columns(person_id: person.id)
    fellow.update_columns(person_id: older_person.id)
    suppressed.update_columns(person_id: surname_only.id)
    create(:census1920_record).update_columns(person_id: person.id)

    Tempfile.create do |manifest|
      records = [record, fellow, suppressed]
      manifest.write(CSV.generate do |csv|
        csv << described_class::KEY_COLUMNS
        records.each { |census_record| csv << [census_record.year, census_record.id, census_record.person_id] }
      end)
      manifest.flush

      summary, rows = report(manifest: manifest.path)

      expect(summary).to include(sampled: 3, evaluated: 3, ranked_first: 1, missing: 2)
      expect(rows[0].to_h).to include('rank' => '1', 'other_linked_household_member' => 'true',
                                     'appearance_in_another_census_year' => 'true')
      expect(rows[1].to_h).to include('birth_year_discrepancy' => '-30', 'failure_reason' => 'birth_year_outside_window')
      expect(rows[2]['failure_reason']).to eq('surname_only_suppressed')

      record.update_columns(person_id: nil)
      summary, rerun_rows = report(manifest: manifest.path)
      expect(summary[:skipped]).to eq(link_changed: 1)
      expect(rerun_rows[0].to_h).to include('person_id' => person.id.to_s, 'status' => 'link_changed')
    end
  end

  it 'samples recorded first links to people already present before the day of the link', versioning: true do
    reviewer = create(:user)
    person = create(:person, created_at: 2.days.ago)
    newly_created = create(:person)
    included = create(:census1910_record)
    excluded = create(:census1910_record)
    create(:census1920_record)

    PaperTrail.request(whodunnit: reviewer.id.to_s) do
      included.update!(person:)
      excluded.update!(person: newly_created)
    end

    summary, rows = report(reviewer_id: reviewer.id)

    expect(summary).to include(sampled: 1, evaluated: 1)
    expect(rows[0].to_h).to include('census_record_id' => included.id.to_s, 'person_id' => person.id.to_s)
  end
end
