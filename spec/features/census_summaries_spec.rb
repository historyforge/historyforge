# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Exploring a census summary' do
  scenario 'keeps the selection when refining a summary and moving between census views', :js do
    allow(Setting).to receive(:census_summaries_enabled?).and_return(true)
    locality = create(:locality)
    building = create(:building, :reviewed, locality:)
    create(:census1900_record, locality:, reviewed_at: Time.current, building:, pob: 'Belgium', sex: 'F', first_name: 'Marie')
    create(:census1900_record, locality:, reviewed_at: Time.current, pob: 'Belgium', sex: 'M', first_name: 'Louis')
    create(:census1900_record, locality:, reviewed_at: Time.current, pob: 'France', sex: 'F', first_name: 'Anne')

    visit census_summary_path(year: 1900, facet: 'pob', summary_locality: locality.id)
    find('thead a', text: 'Records', exact_text: false).click
    expect(page).to have_css('thead th[aria-sort="descending"]', text: 'Records')
    click_button 'Add/edit filters'
    click_button 'Add another condition'
    within(all('[data-filter-condition]').last) { find('select.attribute option[value="sex"]').select_option }
    check 'Female'
    click_button 'Apply filters'

    expect(page).to have_css('#attribute-filters', text: 'Female')
    find('a[aria-label="View records for Belgium"]').click
    expect(page).to have_content('Found 1 record')
    expect(page).to have_css('[role="group"][aria-label="Census summary filters"]', text: 'Belgium')
    click_button 'Map It'

    within('nav[aria-label="Census views"]') do
      expect(page).to have_css('[aria-current="page"]', text: 'Map')
    end
    find('#forge-sidebar-right-toggle').click
    expect(page).to have_content('Found 1 person in 1 building.')
    within('nav[aria-label="Census views"]') { click_link 'Summary' }
    expect(page).to have_select('Summarize by', selected: 'Place of Birth')
    expect(page).to have_css('thead th[aria-sort="descending"]', text: 'Records')

    find('#attribute-filters button[data-edit-scope="sex_in"]').click
    uncheck 'Female'
    check 'Male'
    click_button 'Apply filters'
    expect(page).to have_css('#attribute-filters', text: 'Male')
    expect(page).to have_css('tbody td', exact_text: '1')
    find('button[aria-label="Remove Sex filter"]').click
    expect(page).to have_css('tbody td', exact_text: '2')
  end
end
