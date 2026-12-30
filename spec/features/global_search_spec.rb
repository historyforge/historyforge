# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search from home', :js do
  scenario 'a visitor finds a person by a cross-reference from the default home page' do
    person = create(:person, first_name: 'Ada', last_name: 'March')
    person.names.create!(first_name: 'Ada', last_name: 'Frost')

    visit root_path
    fill_in 'Search HistoryForge', with: 'Ada Frost'
    click_button 'Search'
    expect(page).to have_text('Also recorded as Ada Frost')
    expect(page).to have_select('Record type', selected: 'All records')
    click_link 'Ada March'
    expect(page).to have_current_path(person_path(person))
  end
end

RSpec.describe 'CMS public search', :js do
  scenario 'a stored template without a content slot supports narrowing and a new search' do
    Cms::Page.create!(controller: 'HomeController', action: 'index', title: 'History',
                      template: '<h2>Explore our collection</h2>{{person_finder}}{{home_finder}}')
    create(:person, last_name: 'Foundry')
    building = create(:building, :reviewed, name: 'Foundry Hall')
    visit root_path
    expect(page).to have_text('Explore our collection')
    expect(page).to have_css('#search-people-input[role="combobox"]')
    expect(page).to have_css('#search-buildings-input[role="combobox"]')
    expect(page).to have_css('#public-query', count: 1)
    fill_in 'Search HistoryForge', with: 'Foundry'
    select 'Buildings', from: 'Record type'
    click_button 'Search'
    expect(page).to have_link('Foundry Hall', href: building_path(building))
    expect(page).to have_css('.public-hit', count: 1)
    expect(page).to have_select('Record type', selected: 'Buildings')
    fill_in 'Search HistoryForge', with: 'Notfoundhere'
    click_button 'Search'
    expect(page).to have_text('No matching public records')
    click_link 'Search all records'
    expect(page).to have_select('Record type', selected: 'All records')
  end
end

RSpec.describe 'Search recovery', :js do
  scenario 'a visitor corrects an invalid query in place' do
    create(:person, first_name: 'Grace', last_name: 'Parker')
    visit root_path
    fill_in 'Search HistoryForge', with: '!!!'
    click_button 'Search'
    expect(page).to have_css('[role="alert"]', text: 'Enter a word or number')
    fill_in 'Search HistoryForge', with: 'Parker'
    click_button 'Search'
    expect(page).to have_link('Grace Parker')
  end
end

RSpec.describe 'Forgiving public search', :js do
  scenario 'a visitor follows a spelling suggestion and sees partial names clearly labeled' do
    person = create(:person, first_name: 'Daisy', last_name: 'Drake')
    visit root_path
    select 'People', from: 'Record type'
    fill_in 'Search HistoryForge', with: 'Daisy Drkae'
    click_button 'Search'
    expect(page).to have_text('Did you mean')
    expect(page).to have_no_css('.public-hit')
    click_link 'Daisy Drake'
    expect(page).to have_select('Record type', selected: 'People')
    expect(page).to have_link('Daisy Drake', href: person_path(person))
    fill_in 'Search HistoryForge', with: 'Dai Drak'
    click_button 'Search'
    expect(page).to have_text('Showing names that start')
    expect(page).to have_link('Daisy Drake', href: person_path(person))
  end
end
