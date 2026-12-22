# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'stringio'

RSpec.describe 'people:recalculate_birth_years' do
  it 'previews and repairs only changed estimates without writing history', :versioning do
    shifted = create(:person)
    added = create(:person)
    unchanged = create(:person)
    cleared = create(:person, birth_year: 950)
    unavailable = create(:person)
    exact = create(:person, birth_year: 1840, is_birth_year_estimated: false)
    [shifted, added, unchanged, exact].each_with_index do |person, index|
      create(:census1910_record, person:, age: 30, line_number: index + 1)
    end
    shifted.update_columns(birth_year: 1870)
    added.update_columns(birth_year: nil)
    people = [shifted, added, unchanged, cleared, unavailable, exact]
    history_counts = people.map { |person| [person.versions.count, person.audit_logs.count] }
    timestamps = people.map { |person| person.reload.updated_at }

    allow(People::DetailPageDependencies).to receive(:expire_people).and_call_original

    expect(run_task(apply: nil)).to include(
      'mode' => 'dry_run', 'examined' => 5, 'changed' => 3, 'no_usable_estimate' => 2,
      'added' => 1, 'cleared' => 1, 'shifted_at_least_5_years' => 1, 'shifts_in_years' => { '10' => 1 }
    )
    expect(people.map { |person| person.reload.birth_year }).to eq([1870, nil, 1880, 950, nil, 1840])
    expect(people.map(&:updated_at)).to eq(timestamps)
    expect(People::DetailPageDependencies).not_to have_received(:expire_people)

    expect(run_task(apply: '1')).to include('mode' => 'apply', 'changed' => 3, 'skipped_concurrent_changes' => 0)
    expect(people.map { |person| person.reload.birth_year }).to eq([1880, 1880, 1880, nil, nil, 1840])
    expect(people.values_at(2, 4, 5).map(&:updated_at)).to eq(timestamps.values_at(2, 4, 5))
    expect(people.map { |person| [person.versions.count, person.audit_logs.count] }).to eq(history_counts)

    expect(run_task(apply: '1')).to include('changed' => 0, 'no_usable_estimate' => 2)
    [shifted, added, cleared].each do |person|
      expect(People::DetailPageDependencies).to have_received(:expire_people).with(person.id).once
    end
    expect(People::DetailPageDependencies).to have_received(:expire_people).exactly(3).times
  end

  def run_task(apply:)
    previous = ENV['APPLY']
    original_stdout = $stdout
    ENV['APPLY'] = apply
    $stdout = output = StringIO.new
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join('lib/tasks/people.rake')
      Rake::Task['people:recalculate_birth_years'].invoke
    end
    JSON.parse(output.string)
  ensure
    ENV['APPLY'] = previous
    $stdout = original_stdout
  end
end
