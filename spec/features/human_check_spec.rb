# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census search verification' do
  scenario 'a Turbo visit leaves only the original page and cleared search in history', :js, browser_human_check: true do
    destination = census_search_path(year: 1910, results: 1, s: { last_name_eq: 'Van Dyke' })
    visit people_path
    expect(page).to have_css('#main-header')
    page.execute_script('window.Turbo.visit(arguments[0])', destination)
    expect(page).to have_css('.census-results #grid')
    expect(page).to have_current_path(destination)

    page.go_back
    expect(page).to have_current_path(people_path)
    page.go_forward
    expect(page).to have_current_path(destination)
    expect(page).to have_css('.census-results #grid')
    expect(Recaptcha).to have_received(:api_verification_free).once
  end

  scenario 'a rejected check can be retried without losing the destination', :js, browser_human_check: true do
    human_reply['success'] = false
    destination = census_search_path(year: 1910, results: 1)
    visit destination
    expect(page).to have_css('[role="alert"]', text: 'could not verify')
    human_reply['success'] = true
    click_link 'Try again'
    expect(page).to have_current_path(destination)
    expect(page).to have_css('.census-results #grid')
    expect(Recaptcha).to have_received(:api_verification_free).twice
  end

  scenario 'returns to the filtered and sorted grid when clearance is lost mid-search', :js, browser_human_check: true do
    sheet = { locality: create(:locality), enum_dist: '15', page_number: 2, page_side: 'A', last_name: 'Bell', reviewed_at: Time.current }
    create(:census1910_record, **sheet, first_name: 'Edgar', age: 60, line_number: 1)
    create(:census1910_record, **sheet, first_name: 'Clara', age: 20, line_number: 2)
    create(:census1910_record, **sheet, last_name: 'Jones', age: 10, line_number: 3)

    visit census_search_path(year: 1910, results: 1, s: { last_name_eq: 'Bell' })
    expect(page).to have_css('.ag-row[row-index="0"]', text: 'Edgar')
    expect(Recaptcha).to have_received(:api_verification_free).once

    page.driver.browser.manage.delete_cookie('_hf_session')
    find('.ag-header-cell[col-id="age"] .ag-header-cell-label').click
    expect(page).to have_css('.ag-row[row-index="0"]', text: 'Clara')
    expect(page).to have_css('.ag-row[row-index="1"]', text: 'Edgar')
    expect(Recaptcha).to have_received(:api_verification_free).twice
  end
end
