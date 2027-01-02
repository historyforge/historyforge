# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search instructions', :js, browser_human_check: true do
  include CensusPublicationSettings

  scenario 'a visitor runs a keyword example and can refine the search' do
    set_census_publication(1920, public: true)
    create(:census1920_record, last_name: 'Smith', occupation: 'Blacksmith', reviewed_at: Time.current)
    visit global_search_path
    expect(page).to have_css('h1', text: 'How to search')
    click_link 'Smith blacksmith'
    expect(page).to have_css('.public-hit', text: 'Smith')
    visit global_search_path
    click_link 'blacksmith'
    expect(page).to have_field('Search HistoryForge', with: 'blacksmith')
    expect(page).to have_css('.public-hit', text: 'Blacksmith')
    expect(page).to have_no_text('How to search')
  end

  scenario 'the date examples offer the advertised filters' do
    { 'people born before 1890' => 'People', 'buildings built before 1900' => 'Buildings',
      'photos of parades in 1954' => 'Photographs' }.each do |example, collection|
      visit global_search_path
      click_link example
      within('[aria-label="Suggested filters"]') { expect(page).to have_link(collection) }
      expect(page).to have_no_text('How to search')
    end
  end
end

RSpec.describe 'Public search from home', :js, browser_human_check: true do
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

RSpec.describe 'CMS public search', :js, browser_human_check: true do
  scenario 'a visitor reaches search through Data when the template omits the form' do
    Cms::Page.create!(controller: 'HomeController', action: 'index', title: 'History',
                      template: '<h2>Explore our collection</h2>{{content}}')
    visit root_path
    expect(page).to have_text('Explore our collection')
    expect(page).to have_no_css('#public-query')
    click_link 'Data'
    click_link 'Search HistoryForge'
    expect(page).to have_current_path(global_search_path)
    expect(page).to have_field('Search HistoryForge')
  end

  scenario 'a stored template without a content slot supports narrowing and a new search' do
    Cms::Page.create!(controller: 'HomeController', action: 'index', title: 'History',
                      template: '<h2>Explore our collection</h2>{{person_finder}}{{home_finder}}<section id="explore">{{global_search}}</section>')
    create(:person, last_name: 'Foundry')
    building = create(:building, :reviewed, name: 'Foundry Hall')
    visit root_path
    expect(page).to have_text('Explore our collection')
    expect(page).to have_css('#search-people-input[role="combobox"]')
    expect(page).to have_css('#search-buildings-input[role="combobox"]')
    expect(page).to have_css('#public-query', count: 1)
    expect(page).to have_css('#explore #public-query')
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

RSpec.describe 'Search recovery', :js, browser_human_check: true do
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

RSpec.describe 'Forgiving public search', :js, browser_human_check: true do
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

RSpec.describe 'Structured public search', :js, browser_human_check: true do
  include CensusPublicationSettings

  scenario 'a visitor chooses census filters and opens the same results in the grid' do
    set_census_publication(1920, public: true)
    create(:census1920_record, first_name: 'Alice', sex: 'F', age: 31, reviewed_at: Time.current)
    create(:census1920_record, first_name: 'Ellen', sex: 'F', age: 30, reviewed_at: Time.current)
    visit root_path
    fill_in 'Search HistoryForge', with: '1920 census women over 30'
    click_button 'Search'
    expect(page).to have_text('Sex = F · Age > 30')
    click_link '1920'
    expect(page).to have_css('.public-hit', text: 'Alice')
    expect(page).to have_no_css('.public-hit', text: 'Ellen')
    expect(Recaptcha).to have_received(:api_verification_free).once
    click_link 'Open census grid'
    expect(page).to have_css('.ag-row', text: 'Alice')
    expect(page).to have_no_css('.ag-row', text: 'Ellen')
  end
end

RSpec.shared_context 'school teacher filters' do
  include CensusPublicationSettings

  def expect_school_filters(link)
    filters = Rack::Utils.parse_nested_query(URI(link[:href]).query).fetch('s')
    expect(filters.fetch('sex_in')).to eq(['F'])
    expect(filters.dig('g', '0')).to eq(
      'm' => 'or', 'occupation_cont' => 'school teacher',
      'g' => { '0' => { 'occupation_cont' => 'teacher', 'industry_cont' => 'school' } }
    )
  end

  before do
    set_census_publication(1920, public: true)
    locality = create(:locality)
    [['Alice', 'School Teacher', nil, 'F'], ['Betty', 'Teacher', 'School', 'F'],
     ['Charles', 'School Teacher', nil, 'M'], ['Donald', 'School Teacher', nil, 'M'],
     ['Ellen', 'Teacher', 'College', 'F']].each do |first_name, occupation, industry, sex|
      building = create(:building, :reviewed, locality:)
      create(:census1920_record, locality:, building:, first_name:, occupation:, industry:, sex:,
                                 reviewed_at: Time.current)
    end
  end
end

RSpec.describe 'Mapping a census interpretation', :js, browser_human_check: true do
  include_context 'school teacher filters'

  scenario 'the Forge carries both branches of the occupation filter and its sex restriction' do
    visit global_search_path(q: 'female school teachers', filter: 'us_federal_1920')
    click_link '1920'
    expect(page).to have_css('.public-hit', count: 2)
    expect(page).to have_css('.public-hit', text: 'Alice')
    expect(page).to have_css('.public-hit', text: 'Betty')
    link = find_link('Map on the Forge')
    expect_school_filters(link)
    link.click
    find('#forge-sidebar-right-toggle').click
    expect(page).to have_content('Found 2 people in 2 buildings.')
  end
end

RSpec.describe 'People filter links', :js, browser_human_check: true do
  scenario 'a visitor opens the same year comparison in the People grid' do
    create(:person, first_name: 'Alicia', birth_year: 1889, is_birth_year_estimated: true)
    create(:person, first_name: 'Doris', birth_year: 1890)
    visit root_path
    fill_in 'Search HistoryForge', with: 'people born before 1890'
    click_button 'Search'
    within('[aria-label="Suggested filters"]') { click_link 'People' }
    expect(page).to have_css('.public-hit', text: 'Born about 1889', count: 1)
    click_link 'Open People grid'
    expect(page).to have_css('.ag-row', text: 'Alicia')
    expect(page).to have_no_css('.ag-row', text: 'Doris')
  end
end

RSpec.describe 'Building filter links', :js, browser_human_check: true do
  scenario 'a visitor can map buildings matching the date and type filters' do
    public_type = BuildingType.find_by(name: 'Public').id
    commercial = BuildingType.find_by(name: 'Commercial').id
    create(:building, :reviewed, name: 'Library', year_earliest: 1890, building_type_ids: [public_type])
    create(:building, :reviewed, name: 'Campus', year_earliest: 1901, building_type_ids: [public_type])
    create(:building, :reviewed, name: 'Store', year_earliest: 1890, building_type_ids: [commercial])
    visit global_search_path(q: 'public buildings built before 1900')
    within('[aria-label="Suggested filters"]') { click_link 'Buildings' }
    expect(page).to have_css('.public-hit', count: 1)
    expect(page).to have_css('.public-hit', text: 'Library')
    expect(page).to have_text('Built 1890')
    expect(page).to have_link('Open Buildings grid')
    click_link 'Map on the Forge'
    find('#forge-sidebar-right-toggle').click
    expect(page).to have_content('Showing 1 building.')
  end
end

RSpec.describe 'Photograph filters', :js, browser_human_check: true do
  scenario 'a visitor chooses a photograph date and follows the matching public record' do
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption: 'Market day', date_text: '1954?', date_year: '1954', reviewed_at: Time.current,
                         created_by: create(:user),
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
    visit global_search_path(q: 'photos of Market in 1954')
    within('[aria-label="Suggested filters"]') { click_link 'Photographs' }
    expect(page).to have_css('.public-hit', text: '1954?')
    expect(page).to have_no_link('Map on the Forge')
    click_link 'Market day'
    expect(page).to have_current_path(photograph_path(photo))
  end
end
