# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Unknown age and calendar entries in Census transcription' do
  include CensusPublicationSettings
  include_context 'Census transcription'

  scenario 'enters, retains, and intentionally clears unknown 1950 age and birth month', :js do
    set_census_publication(1950, public: true, private: true)
    locality = create(:locality)
    sign_in create(:census_taker)
    visit new_census_record_path(year: 1950)
    fill_in 'census_record_page_number', with: '2'
    select 'A', from: 'census_record_page_side'
    fill_in 'census_record_line_number', with: '3'
    fill_in 'census_record_county', with: 'Tompkins'
    fill_in 'city', with: 'Ithaca'
    fill_in 'census_record_enum_dist', with: '1'
    select locality.name, from: 'census_record_locality_id'
    fill_in 'census_record_family_id', with: '1'
    fill_in 'census_record_first_name', with: 'Daisy'
    fill_in 'census_record_last_name', with: 'Drake'
    fill_in 'census_record_relation_to_head', with: 'Head'
    choose 'F - Female', name: 'census_record[sex]'
    expect(find_field('census_record_age')[:max]).to eq('130')
    fill_in 'census_record_age', with: '999'
    choose 'Un - Unknown', name: 'census_record[birth_month]'
    click_button 'Save', exact: true

    expect(page).to have_css('h1', text: 'Drake, Daisy')
    record = Census1950Record.find_by!(first_name: 'Daisy', last_name: 'Drake')
    expect(record.age).to eq(999)
    expect(record.birth_month).to eq(999)

    click_link 'Edit'
    expect(page).to have_field('census_record_age', with: '999')
    expect(page).to have_checked_field('Un - Unknown', name: 'census_record[birth_month]')
    fill_in 'census_record_notes', with: 'Rechecked the transcription'
    save_census_edit(record)
    expect(record.reload).to have_attributes(age: 999, birth_month: 999)

    click_link 'Edit'
    fill_in 'census_record_age', with: ''
    choose 'Left blank', name: 'census_record[birth_month]'
    save_census_edit(record)
    expect(record.reload).to have_attributes(age: nil, birth_month: nil)
  end

  scenario 'uses unknown month choices without changing the 1900 field contract', :js do
    caller = create(:census_taker)
    sign_in caller
    locality = create(:locality)
    name = { first_name: 'Daisy', last_name: 'Drake', sex: 'F', race: 'W', family_id: '1', line_number: 1,
             page_number: 1, county: 'Tompkins', state: 'New York', locality:, created_by: caller }
    early = create(:census1870_record, **name, post_office: 'Ithaca')
    middle = create(:census1880_record, **name, page_side: 'A', enum_dist: '1', relation_to_head: 'Head')
    later = create(:census1900_record, **name)

    [early, middle, later].each do |record|
      visit edit_census_record_path(year: record.year, id: record.id)
      choose 'Un - Unknown', name: 'census_record[birth_month]'
      choose 'Un - Unknown', name: 'census_record[marriage_month]' if record == early
      save_census_edit(record)
      expect(record.reload[:birth_month]).to eq(999)
      expect(record[:marriage_month]).to eq(999) if record == early
      expect(record.birth_month).to eq('unknown') if record == later
    end
  end

  scenario 'displays blank ages, infant ages, and unknown month counts distinctly', driver: :rack_test do
    sign_in create(:administrator)
    locality = create(:locality)
    year = { locality:, last_name: 'Drake', sex: 'F', race: 'W', family_id: '1', enum_dist: '1',
             page_number: 1, page_side: 'A', relation_to_head: 'Head' }
    blank_age = create(:census1950_record, **year, first_name: 'Daisy', line_number: 1)
    infant = create(:census1950_record, **year, first_name: 'Dora', line_number: 2, birth_month: 2)
    unknown_age = create(:census1900_record, age: nil, age_months: 999, attended_school: 999,
                                             years_married: 999, notes: '999')
    known_duration = create(:census1900_record, years_married: 7)

    visit grid_census_records_path(year: 1950, format: :json, f: %w[name age])
    ages = JSON.parse(page.body).to_h { |row| [row.fetch('name').fetch('id'), row['age']] }
    expect(ages).to include(blank_age.id => nil, infant.id => '<1')

    visit polymorphic_path(infant)
    within('.readonly-form') { expect(page).to have_text('Under 1', count: 1) }

    columns = %w[name age attended_school years_married notes]
    visit grid_census_records_path(year: 1900, format: :json, f: columns)
    rows = JSON.parse(page.body).index_by { |entry| entry.fetch('name').fetch('id') }
    expect(rows.fetch(unknown_age.id)).to include(
      'age' => 'Un.', 'attended_school' => 'Un.', 'years_married' => 'Un.', 'notes' => '999'
    )
    expect(rows.fetch(known_duration.id)).to include('years_married' => 7)
  end
end
