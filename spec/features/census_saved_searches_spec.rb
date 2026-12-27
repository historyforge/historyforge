# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census saved searches' do
  scenario 'replays legacy and canonical searches for the same census', :js, browser_human_check: true do
    create(:census1910_record, last_name: 'RegistryReplayAble', reviewed_at: Time.current)
    create(:census1910_record, last_name: 'RegistryReplayZed', reviewed_at: Time.current)
    create(:census1910_record, last_name: 'RegistryExcluded', reviewed_at: Time.current)
    query = {
      s: { last_name_start: 'RegistryReplay' }, sort: { '0' => { colId: 'name', sort: 'desc' } }, results: '1'
    }.to_query
    searches = [
      { name: 'Legacy search', url: "/census/1910?#{query}" },
      { name: 'Canonical search', url: "/census/us/1910/search?#{query}" },
      { name: 'Different jurisdiction', url: "/census/us-ny/1910/search?#{query}" }
    ]

    visit root_path
    page.execute_script("localStorage.setItem('saved_searches_census', arguments[0])", searches.to_json)

    %w[Legacy Canonical].each do |source|
      visit census_records_path(year: 1910)
      click_button 'Load Search'
      expect(page).to have_no_link('Different jurisdiction')
      click_link "#{source} search"

      destination = source == 'Legacy' ? census_records_path(year: 1910) : census_search_path(year: 1910)
      expect(page).to have_current_path(destination, ignore_query: true)
      expect(page).to have_text('2 matching records')
      within '#grid' do
        expect(page).to have_text('RegistryReplayZed')
        expect(page).to have_text('RegistryReplayAble')
        expect(page).to have_no_text('RegistryExcluded')
        expect(page.text.index('RegistryReplayZed')).to be < page.text.index('RegistryReplayAble')
      end
    end
  end
end
