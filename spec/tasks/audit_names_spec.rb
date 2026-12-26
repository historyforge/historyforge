# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'people:audit_names' do
  it 'does not flag a preferred name and distinct variant from real Census links' do
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh', sex: 'F')
    name = { person:, first_name: 'Sophie', last_name: 'Marsh', sex: 'F' }
    create(:census1910_record, **name, middle_name: 'J')
    create(:census1920_record, **name, middle_name: 'June', name_suffix: 'Jr')
    create(:census1930_record, **name.merge(first_name: 'Sophia'), middle_name: 'Jean')
    expect(person.reload.variant_names.map(&:name)).to eq(['Sophia Jean Marsh'])

    run_task

    expect(person.flags.reload).to be_empty
  end

  it 'persists a flag for existing rows with the same first and last names' do
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    person.names.create!(first_name: 'Sophia', middle_name: 'Jean', last_name: 'Marsh')
    person.names.create!(first_name: 'Sophia', middle_name: 'May', last_name: 'Marsh', name_suffix: 'Jr')

    run_task

    flag = person.flags.reload.sole
    expect(flag).to be_persisted
    expect(flag).to have_attributes(reason: 'incorrect', message: include('Sophia Marsh'))
  end

  it 'reuses the persisted flag when auditing an exact preferred-name duplicate again' do
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    person.names.create!(first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    run_task
    flag = person.flags.reload.sole

    run_task

    expect(person.flags.reload).to eq([flag])
  end

  it 'tracks an open generated flag separately from resolved and user-submitted flags' do
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    person.names.create!(first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    message = 'Possible duplicate name variant: "Sophie Marsh".'
    resolved_at = 1.day.ago
    resolved = person.flags.create!(reason: 'incorrect', message:, resolved_at:)
    user = create(:active_user)
    submitted = person.flags.create!(reason: 'incorrect', message:, flagged_by: user)

    2.times { run_task }

    generated = person.flags.unresolved.where(user_id: nil).sole
    expect(generated).to have_attributes(reason: 'incorrect', message:)
    expect(resolved.reload).to have_attributes(resolved_at: be_within(1.second).of(resolved_at), user_id: nil)
    expect(submitted.reload).to have_attributes(resolved_at: nil, flagged_by: user)
  end

  def run_task
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join('lib/tasks/people.rake')
      Rake::Task['people:audit_names'].invoke
    end
  end
end
