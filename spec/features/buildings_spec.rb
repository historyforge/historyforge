# frozen_string_literal: true

require "rails_helper"

RSpec.describe "buildings" do
  # TODO: merge a building

  scenario "search buildings" do
    locality = create(:locality)
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Tioga", prefix: "N", suffix: "St")])
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Titus", prefix: "N", suffix: "Ave")])
    create(:building, :reviewed, locality:, addresses: [build(:address, house_number: "405", name: "Tioga", prefix: "S", suffix: "St")])
    create(:building, locality:, addresses: [build(:address, house_number: "405", name: "Cayuga", prefix: "N", suffix: "St")])

    visit buildings_path

    expect(page).to have_content "Buildings"
    expect(page).to have_content "Found 3 records"
    click_button "Add/edit filters"
    select "Street Address"
    select "contains"
    fill_in with: "405 N Titus"
    click_on "Apply filters"
    expect(page).to have_content "Found 1 record"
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

  scenario "returning to Buildings loads rows for the restored filters", :js do
    sign_in create(:administrator)
    matching = create(:building, :reviewed, addresses: [build(:address, name: "Foundry")])
    other = create(:building, :reviewed, addresses: [build(:address, name: "Market")])
    visit buildings_path(s: { street_address_cont: "Foundry" })

    matching_link = %Q(#grid a[href^="#{building_path(matching)}?"])
    other_link = %Q(#grid a[href^="#{building_path(other)}?"])
    find(matching_link).click
    expect(page).to have_current_path(building_path(matching), ignore_query: true)
    expect(page).to have_link("View All", href: buildings_path)

    within "#main-header" do
      click_link "Data"
      click_link "Buildings"
    end

    expect(page).to have_content("Found 1 record")
    expect(page).to have_css(matching_link)
    expect(page).to have_no_css(other_link)
  end

  scenario "clearing a historical MiniForge overlay keeps the street map and building marker", :js do
    building = create(:building, :reviewed)
    overlay = MapOverlay.create!(name: "1888 Sanborn Atlas", year_depicted: 1888, active: true,
                                url: "https://maps.historyforge.net/mosaics/wms/185")
    historical_tiles = "#miniforge .leaflet-historicalMaps-pane .leaflet-layer"
    street_attribution = "#miniforge .leaflet-control-attribution"
    building_marker = "#miniforge .leaflet-marker-pane .leaflet-marker-icon"
    layer_selector = "#miniforge-controls select"

    visit building_path(building)
    find(layer_selector).select(overlay.name)
    expect(page).to have_css(historical_tiles, visible: :all)

    page.refresh
    expect(page).to have_css("#{layer_selector} option:checked", text: overlay.name, visible: :all)
    expect(page).to have_css(historical_tiles, visible: :all)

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
