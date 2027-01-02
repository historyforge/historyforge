# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search locality picker', :js, browser_human_check: true do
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

RSpec.describe 'Local search links', :js, browser_human_check: true do
  include CensusPublicationSettings

  let(:local) { create(:locality, name: 'Lansing') }
  let(:other) { create(:locality, name: 'Ithaca') }

  def open_filters(query, filter, count: 1)
    visit global_search_path(q: query, filter:, interpret: 'filters', locality_slug: local.slug)
    expect(page).to have_css('.public-hit', count:)
    expect(page).to have_css('#public-scope', text: local.name)
  end

  def local_link(label)
    link = find_link(label)
    expect(Rack::Utils.parse_nested_query(URI(link[:href]).query)).to include('locality_slug' => local.slug)
    link[:href]
  end

  def open_map(url, message)
    visit url
    find('#forge-sidebar-right-toggle').click
    expect(page).to have_content(message)
  end

  scenario 'the People grid keeps the locality and birth year' do
    create(:person, first_name: 'Alicia', birth_year: 1880, localities: [local])
    create(:person, first_name: 'Doris', birth_year: 1880, localities: [other])
    create(:person, first_name: 'Betty', birth_year: 1891, localities: [local])
    open_filters('people born before 1890', 'person')
    visit local_link('Open People grid')
    expect(page).to have_css('.ag-row', text: 'Alicia')
    expect(page).to have_no_css('.ag-row', text: /Doris|Betty/)
  end

  scenario 'an administrator follows the same filters into a grid and map with review access' do
    sign_in create(:administrator)
    create(:building, :reviewed, locality: local, name: 'Library', year_earliest: 1880)
    draft = create(:building, locality: local, name: 'Bank', year_earliest: 1880)
    create(:building, :reviewed, locality: other, year_earliest: 1880)
    create(:building, :reviewed, locality: local, year_earliest: 1901)
    open_filters('buildings built before 1900', 'building', count: 2)
    expect(page).to have_css('.public-hit', text: 'Bank')
    expect(page).to have_css('.public-hit', text: 'Library')
    map = local_link('Map on the Forge')
    click_link 'Open Buildings grid'
    expect(page).to have_content('2 matching records')
    expect(page).to have_link(href: %r{#{building_path(draft)}\?})
    open_map(map, 'Showing 2 buildings.')
  end

  scenario 'the Buildings grid and map keep both restrictions' do
    house = create(:building, :reviewed, locality: local, year_earliest: 1880)
    create(:building, :reviewed, locality: other, year_earliest: 1880)
    create(:building, :reviewed, locality: local, year_earliest: 1901)
    open_filters('buildings built before 1900', 'building')
    map = local_link('Map on the Forge')
    visit local_link('Open Buildings grid')
    expect(page).to have_content('1 matching record')
    expect(page).to have_link(href: %r{#{building_path(house)}\?})
    open_map(map, 'Showing 1 building.')
  end

  scenario 'the census grid, map and return link keep the selected locality' do
    set_census_publication(1920, public: true)
    [['Alice', local, 31], ['Betty', other, 31], ['Ellen', local, 30]].each do |name, locality, age|
      building = create(:building, :reviewed, locality:)
      create(:census1920_record, first_name: name, locality:, building:, age:, reviewed_at: Time.current)
    end
    open_filters('over 30', 'us_federal_1920')
    map = local_link('Map on the Forge')
    grid = local_link('Open census grid')
    expect(Rack::Utils.parse_nested_query(URI(map).query)['census_return']).to eq(URI(grid).request_uri)
    visit grid
    expect(page).to have_css('.ag-row', text: 'Alice')
    expect(page).to have_no_css('.ag-row', text: /Betty|Ellen/)
    open_map(map, 'Found 1 person in 1 building.')
  end
end
