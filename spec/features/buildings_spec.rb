# frozen_string_literal: true

require "rails_helper"

RSpec.describe "buildings" do
  include WmsFixture
  # TODO: merge a building

  scenario 'saves buildings unreviewed and reviews them from the detail page', :js do
    sign_in create(:builder)
    building = create(:building)
    visit edit_building_path(building)
    expect(page).to have_no_button('Review')
    fill_in 'Name', with: 'Edited warehouse'
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_current_path(building_path(building))
    expect(building.reload).to have_attributes(name: 'Edited warehouse', reviewed_at: nil)

    visit new_building_path
    expect(page).to have_no_button('Review')
    fill_in 'Name', with: 'New warehouse'
    within('#building-addresses') do
      fill_in 'No.', with: '123'
      fill_in 'Street', with: 'Chamberlain'
    end
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_link('Review', exact: true)
    created = Building.find_by!(name: 'New warehouse')
    expect(page).to have_current_path(building_path(created))
    expect(created).not_to be_reviewed

    click_link 'Review', exact: true
    expect(page).to have_content('Building reviewed.')
    expect(created.reload).to be_reviewed
  end

  scenario "search buildings" do
    locality = create(:locality)
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Tioga", prefix: "N", suffix: "St")])
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Titus", prefix: "N", suffix: "Ave")])
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Tioga", prefix: "S", suffix: "St")])
    create(:building, locality:, addresses: [build(:address, house_number: "405", name: "Cayuga", prefix: "N", suffix: "St")])

    visit buildings_path

    expect(page).to have_content "Buildings"
    expect(page).to have_content "3 matching records"
    click_button "Add/edit filters"
    select "Street Address"
    select "contains"
    fill_in with: "405 N Titus"
    click_on "Apply filters"
    expect(page).to have_content "1 matching record"
    # sleep 1 # Otherwise sometimes it says it can't find View
    expect(page).to have_content "405 N Titus Ave", wait: 5
    click_on "405 N Titus Ave"
    expect(page).to have_content "405 N Titus Ave"
  end

  scenario "a saved scope and its fields survive returning to the grid", :js do
    sign_in create(:administrator)
    building = create(:building, :reviewed, building_type_ids: [3], addresses: [build(:address, name: "Foundry")])
    visit buildings_path(s: { street_address_cont: "Foundry" })

    click_button 'Columns', exact: true
    check 'f_city'
    click_button 'Apply columns'
    expect(page).to have_css('.ag-header-cell[col-id=city]')

    click_button "Quick filters", exact: true
    find('label[for="scope_unpeopled"]').click
    expect(page).to have_current_path(/scope=unpeopled/)
    accept_prompt(with: "Unpeopled <b>buildings</b>") { click_button "Save It" }
    expect(page).to have_css("#alerts [role=status]", text: "Saved search on this browser.")

    record_link = %(#grid a[href^="#{building_path(building)}?"])
    find(record_link).click
    expect(page).to have_current_path(building_path(building), ignore_query: true)
    expect(page).to have_css("#miniforge .leaflet-container")
    page.go_back
    expect(page).to have_current_path(/scope=unpeopled/)
    expect(page).to have_css(record_link)
    expect(page).to have_css(".ag-header-cell[col-id=city]")
    click_button "Load Search"
    expect(page).to have_css(%q(.dropdown-menu a[href*="scope=unpeopled"]), text: "Unpeopled <b>buildings</b>")
    saved_search = find_link('Unpeopled <b>buildings</b>')
    expect(Rack::Utils.parse_nested_query(URI.parse(saved_search[:href]).query)).not_to have_key('f')

    click_button 'Load Search'
    click_button 'Columns', exact: true
    click_button 'Restore default columns'
    expect(page).to have_no_css('.ag-header-cell[col-id=city]')
    click_button 'Load Search'
    click_link 'Unpeopled <b>buildings</b>'
    expect(page).to have_css(record_link)
    expect(page).to have_no_css('.ag-header-cell[col-id=city]')
  end

  [true, false].each do |cache_enabled|
    scenario "keeps Building search criteria through navigation and locality changes with caching #{cache_enabled ? 'on' : 'off'}", :js do
      allow(DetailPages::Cache).to receive(:enabled?).and_return(cache_enabled)
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      locality, other_locality = create_list(:locality, 2)
      first = create(:building, :reviewed, locality:, addresses: [build(:address, name: 'Foundry')])
      other = create(:building, :reviewed, locality: other_locality, addresses: [build(:address, name: 'Market')])
      second = create(:building, :reviewed, locality:, addresses: [build(:address, name: 'Foundry')])
      overlay = MapOverlay.create!(name: 'Market Street Atlas', year_depicted: 1888, active: true,
                                  url: wms_endpoint, localities: [other_locality])
      navigation = { results: '1', s: { street_address_cont: 'Foundry' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
      search_path = buildings_path(**navigation)
      first_path = building_path(first, navigation:)
      second_path = building_path(second, navigation:)
      first_link = %(#grid a[href^="#{building_path(first)}?"])
      other_link = %(#grid a[href^="#{building_path(other)}?"])
      navigation_bar = 'nav[aria-label="Record navigation"][data-record-navigation]'
      results_query = /navigation%5Bresults%5D=1/
      picker = 'li[data-locality-picker]'
      picker_label = "#{picker} a[data-locality-picker-label]"
      map_options = '#miniforge-controls select option'

      visit building_path(first)
      expect(page).to have_css(map_options, text: overlay.name, visible: :all)
      visit search_path
      find(first_link).click
      expect(page).to have_current_path(first_path)
      other_tab = open_new_window
      within_window(other_tab) do
        visit buildings_path(s: { street_address_cont: 'Market' })
        expect(page).to have_css(other_link)
        expect(page).to have_no_css(first_link)
      end

      within(navigation_bar) { click_link 'Next', href: results_query }
      expect(page).to have_current_path(second_path)
      within(navigation_bar) { click_link 'Previous', href: results_query }
      expect(page).to have_current_path(first_path)

      within(picker) do
        click_link 'Localities', exact: true
        click_button locality.short_name, exact: true
      end
      expect(page).to have_current_path(first_path)
      expect(page).to have_css(picker_label, exact_text: locality.short_name)
      expect(page).to have_css('#miniforge .leaflet-container')
      expect(page).to have_no_css(map_options, text: overlay.name, visible: :all)

      within(picker) do
        click_link locality.short_name, exact: true
        click_button 'Show All', exact: true
      end
      expect(page).to have_current_path(first_path)
      expect(page).to have_css(picker_label, exact_text: 'Localities')
      expect(page).to have_css(map_options, text: overlay.name, visible: :all)
      within(navigation_bar) { click_link 'Return to search', href: results_query }

      expect(page).to have_current_path(search_path)
      expect(page).to have_content('2 matching records')
      expect(page).to have_css(first_link)
      expect(page).to have_no_css(other_link)
    end
  end

  scenario "MiniForge restores the published XYZ revision on reload", :js do
    building = create(:building, :reviewed)
    overlay = MapOverlay.create!(name: "Published atlas", year_depicted: 1888, active: true, url: xyz_template)
    visit building_path(building)
    find("#miniforge-controls select").select(overlay.name)
    expect_xyz_tile("#miniforge .leaflet-historicalMaps-pane")
    page.refresh
    expect_xyz_tile("#miniforge .leaflet-historicalMaps-pane")
  end

  scenario "clearing a historical MiniForge overlay keeps the street map and building marker", :js do
    building = create(:building, :reviewed)
    overlay = MapOverlay.create!(name: "1888 Sanborn Atlas", year_depicted: 1888, active: true,
                                url: wms_endpoint)
    historical_tiles = "#miniforge .leaflet-historicalMaps-pane .leaflet-layer"
    street_attribution = "#miniforge .leaflet-control-attribution"
    building_marker = "#miniforge .leaflet-marker-pane .leaflet-marker-icon"
    layer_selector = "#miniforge-controls select"

    visit building_path(building)
    find(layer_selector).select(overlay.name)
    expect(page).to have_css(historical_tiles, visible: :all)
    expect_wms_tile(historical_tiles)

    page.refresh
    expect(page).to have_css("#{layer_selector} option:checked", text: overlay.name, visible: :all)
    expect(page).to have_css(historical_tiles, visible: :all)
    expect_wms_tile(historical_tiles)

    find(layer_selector).select("No historic map")
    expect(page).to have_no_css(historical_tiles, visible: :all)
    expect(page).to have_css(street_attribution, text: "OpenStreetMap")
    expect(page).to have_css(building_marker)

    page.refresh
    expect(page).to have_css("#{layer_selector} option:checked", text: "No historic map", visible: :all)
    expect(page).to have_css(building_marker)
    expect(page).to have_css(street_attribution, text: "OpenStreetMap")
    expect(page).to have_no_css(historical_tiles, visible: :all)
  end

  scenario "edits address history with the building links section closed", :js do
    sign_in create(:builder)
    building = create(:building, addresses: [
      build(:address, house_number: '207', name: 'Adams', suffix: 'St'),
      build(:address, is_primary: false, house_number: '15', name: 'Adams', suffix: 'St'),
    ])

    visit edit_building_path(building)
    history = find('.card', text: 'Address history')
    within(history) do
      expect(page).to have_no_css('dialog[open]')
      rows = all('.list-group-item.nested-form-item', count: 2)
      within(rows.first) do
        expect(page).to have_field('Suffix', with: 'St')
        fill_in 'As of year', with: '1899'
      end
      within(rows.last) { find('button[aria-label="Remove address"]').click }
      within('.address-history-actions') do
        expect(page).to have_button('Add an address')
        expect(page).to have_button('Record a split')
        expect(page).to have_button('Record a combination')
      end
      click_button 'Add an address'
      within(all('.list-group-item.nested-form-item:not(.removed)', count: 2).last) do
        fill_in 'No.', with: '42'
        fill_in 'Street', with: 'Adams'
        select 'St', from: 'Suffix'
        fill_in 'As of year', with: '1905'
      end
    end

    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_text('Building updated.')
    expect(building.addresses.reload.pluck(:house_number, :year)).to contain_exactly(['207', 1899], ['42', 1905])
    expect(building.incoming_history).to be_empty
  end

  scenario "address history shows both transitions and the recorded addresses in order", :js do
    locality = create(:locality, name: 'Town of Ithaca')
    earlier = create(:building, :reviewed, locality:, addresses: [
      build(:address, house_number: '13', prefix: nil, name: 'Adams', suffix: 'St', city: nil),
    ])
    building = create(:building, :reviewed, locality:, addresses: [
      build(:address, is_primary: false, house_number: '15', prefix: nil, name: 'Adams', suffix: 'St', year: 1899),
      build(:address, is_primary: false, house_number: '17', prefix: nil, name: 'Adams', suffix: 'St'),
      build(:address, house_number: '207', prefix: 'N', name: 'Adams', suffix: 'St', city: 'Ithaca', year: 1919),
    ])
    later = create(:building, :reviewed, locality:, addresses: [
      build(:address, house_number: '209', prefix: nil, name: 'Adams', suffix: 'St', city: nil),
    ])
    building.update!(parent: earlier, hive_year: 1889)
    building.update!(combined_into: later, combined_year: 1940)

    sign_in create(:builder)
    visit edit_building_path(building)
    within('.address-history-rows') do
      within('.later-building-row:has(+ #building-addresses)') do
        expect(page).to have_text('Combined into 209 Adams St')
        expect(page).to have_link('View building (new tab)', href: building_path(later))
        expect(page).to have_text('First year recorded as one dwelling: 1940')
      end
      rows = all('#building-addresses .list-group-item', count: 3)
      expect(rows.map { |record| record.find_field('No.').value }).to eq(%w[207 15 17])
      expect(rows.map { |record| record.find_field('As of year').value }).to eq(['1919', '1899', ''])
      within(rows.first) do
        expect(page).to have_checked_field('Main')
        expect(page).to have_field('Prefix', with: 'N')
        expect(page).to have_field('Street', with: 'Adams')
        expect(page).to have_field('Suffix', with: 'St')
        expect(page).to have_field('Place', with: 'Ithaca')
        fill_in 'As of year', with: '1925'
      end
      within('#building-addresses + #earlier-buildings') do
        expect(page).to have_text('Split off from 13 Adams St. First year recorded separately 1889.')
        expect(page).to have_button('Edit split')
      end
    end
    within('.address-history-actions') do
      expect(page).to have_button('Add an address')
      expect(page).to have_no_button('Record a split')
      expect(page).to have_no_button('Record a combination')
    end

    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_content('Building updated.')
    expect(building.reload.address.year).to eq(1925)
    expect(building.hive_year).to eq(1889)
    expect(building.combined_year).to eq(1940)

    using_session(:guest) do
      visit building_path(building)
      within(:xpath, '//dt[normalize-space(.)="Address"]/following-sibling::dd[1]') do
        expect(page).to have_text('207 N Adams St, Ithaca, Town of Ithaca (as of 1925)')
        expect(page).to have_text('15 Adams St, Ithaca, Town of Ithaca (as of 1899)')
        expect(page).to have_text('17 Adams St, Ithaca, Town of Ithaca')
        expect(page).to have_link('Split from 13 Adams St', href: building_path(earlier))
        expect(page).to have_link('Combined into 209 Adams St', href: building_path(later))
        expect(page).to have_text('First year recorded separately: 1889')
        expect(page).to have_text('First year recorded as one dwelling: 1940')
      end
    end
  end

  scenario "edit buildings" do
    sign_in create(:builder)
    building = create(:building, addresses: [build(:address, house_number: "405", name: "Cayuga", prefix: "N", suffix: "St")])

    visit edit_building_path(building)
    # expect(page).to have_content '405 N Cayuga St'
    # click_on 'Edit'
    expect(page).to have_content building.name
    fill_in "Year Built", with: "1867"
    fill_in "Year Demolished", with: "1945"
    click_on "Save", match: :first
    expect(page).to have_content "1867"
    expect(page).to have_content "1945"
    click_on "Edit"
    expect(page).to have_no_content "Delete"
  end

  scenario "delete a building" do
    sign_in create(:administrator)
    building = create(:building, addresses: [build(:address, house_number: "405", name: "Cayuga", prefix: "N", suffix: "St")])

    visit edit_building_path(building)

    expect(page).to have_content building.name
    accept_confirm { click_link "Delete" }
    expect(page).to have_content "Building deleted"
  end

  scenario "add a building" do
    locality = create(:locality)
    sign_in create(:builder)
    visit buildings_path
    click_link "Add New Record"
    expect(page).to have_content "New Building"
    fill_in "Building Name", with: "The David Building"
    check "Commercial"
    fill_in "Year Built", with: "1949"
    fill_in with: "125", id: "building_addresses_attributes_0_house_number"
    select "N" #, id: 'building_addresses_attributes_0_prefix'
    fill_in with: "Cayuga", id: "building_addresses_attributes_0_name"
    select "St" #, id: 'building_addresses_attributes_0_suffix'
    fill_in with: "Ithaca", id: "building_addresses_attributes_0_city"
    select locality.name
    click_on "Save"
    expect(page).to have_content "The David Building"
  end
end
