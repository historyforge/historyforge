# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search locality picker', :js do
  scenario 'switching locality restarts the search and Show All preserves the query and type' do
    create(:locality, name: 'Lansing')
    ithaca = create(:locality, name: 'Ithaca')
    create_list(:building, 21, :reviewed, name: 'Parade Hall', locality: ithaca)
    visit global_search_path(q: 'Parade', filter: 'building', page: 2)
    expect(page).to have_css('.public-hit', count: 1)
    find('[data-locality-picker-label]').click
    click_button 'Lansing'
    expect(page).to have_css('#public-scope', text: 'Public records in Lansing')
    expect(page).to have_text('No matching public records')
    click_button 'Search all localities'
    expect(page).to have_css('#public-scope', text: 'Public records across all localities')
    expect(page).to have_css('[data-locality-picker-label]', text: 'Localities')
    expect(page).to have_field('Search HistoryForge', with: 'Parade')
    expect(page).to have_select('Record type', selected: 'Buildings')
    expect(page).to have_css('.public-hit', count: 20)
    expect(page).to have_no_button('Search all localities')
  end
end
