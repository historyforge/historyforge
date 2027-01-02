# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The Forge" do
  include WmsFixture
  include CensusRegistryFixture
  include CensusPublicationSettings
  scenario "opens header links as normal page navigation", :js do
    visit forge_path
    find("#near-me-button", wait: 10)

    within("#main-header") do
      click_link "More"
      click_link "Contact"
    end

    expect(page).to have_current_path(contact_path)
  end

  scenario "opens full building and photograph records from the public map", :js do
    instructions = 'https://example.org/lookup.pdf'
    inventory = 'https://example.org/inventory'
    building = create(:building, :reviewed, description: <<~HTML)
      <h3>Forest Home history</h3>
      <p>See <a href="#{instructions}" onclick="return false">Lookup Instructions</a>.</p>
      <p>Inventory: #{inventory}.</p>
    HTML
    photo = Photograph.new(buildings: [building], caption: 'Forest Home map', reviewed_at: Time.current)
    File.open(Rails.root.join('public/favicon-32x32.png')) do |image|
      photo.file.attach(io: image, filename: 'map.png', content_type: 'image/png')
      photo.save!
    end

    visit forge_path
    find('#map .leaflet-overlay-pane path.leaflet-interactive', wait: 10).click

    within('.forge-record-overlay[open]') do
      expect(page).to have_css('h3', text: 'Forest Home history')
      instructions_link = find_link('Lookup Instructions', href: instructions)
      expect(instructions_link[:onclick]).to be_nil
      expect(page).to have_text("Inventory: #{inventory}.")
      expect(page).to have_no_link(inventory, href: inventory)
      building_tab = window_opened_by { click_link 'View full building record' }
      within_window(building_tab) do
        expect(page).to have_current_path(building_path(building))
        within('#building-description') do
          expect(page).to have_link('Lookup Instructions', href: instructions)
          expect(page).to have_no_link(inventory, href: inventory)
        end
      end
      building_tab.close
      find('button.forge-place-hero').click
    end

    within('.forge-photo-overlay[open]') do
      expect(page).to have_link('View building details', href: building_path(building))
      photo_tab = window_opened_by { click_link 'View full photograph record' }
      within_window(photo_tab) do
        expect(page).to have_current_path(building_photograph_path(building, photo))
        expect(page).to have_css('#photograph-page', text: photo.caption)
        expect(page).to have_link(building.addresses.first.address_with_year.squish, href: building_path(building))
      end
      photo_tab.close
    end
  end

  scenario "uses the whole screen for the kiosk and keeps its census filters", :js do
    visit kiosk_path(people: 1900)
    find("#near-me-button", wait: 10)

    expect(page).to have_no_css("#main-header", visible: :all)
    expect(page).to have_no_css('[aria-label="Census view"]', visible: :all)
    expect(page.evaluate_script('document.querySelector("#map-wrapper").getBoundingClientRect().top')).to eq(0)

    find("#forge-sidebar-right-toggle").click
    within("#forge-right-col") do
      expect(page).to have_no_css('[aria-label="Census view"]', visible: :all)
      expect(page).to have_button("RESET")
      click_button "Add/edit filters"
      find("#newAttributeFilter select.attribute option[value=sex]").select_option
    end

    expect(page).to have_css("#newAttributeFilter.show", text: "Sex")
    expect(page).to have_current_path(kiosk_path, ignore_query: true)
  end

  scenario "filters 1940 wages by a dollar amount or a special code", :js do
    user = create(:census_taker)
    sign_in user
    locality = create(:locality)
    %w[900 1000 5000+].each do |value|
      building = create(:building, :reviewed, locality:)
      create(:census1940_record, building:, locality:, wages_or_salary: value,
             reviewed_at: Time.current, reviewed_by: user)
    end

    visit forge_path
    find("#forge-sidebar-right-toggle", wait: 10).click
    find("select", text: "Select a year to search").find("option", text: "1940", exact_text: true).select_option
    click_button "Add/edit filters"
    find("#newAttributeFilter select.attribute option[value=wages_or_salary_amount]").select_option

    within("#newAttributeFilter") do
      find("select.scope").find("option", text: "less than", exact_text: true).select_option
      find("input[type=number]").set("1000")
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 1 person in 1 building.")

    within("#forge-right-col") do
      expect(page).to have_link("View matching records", href: %r{/census/us/1940/search\?})
      expect(page).to have_link("Summarize these records", href: %r{/census/us/1940/summary\?})
      expect(page).to have_no_css('a', text: /Back to .* (List|Summary)/)
    end

    find("button[data-edit-scope=wages_or_salary_amount_lt]").ancestor(".attribute-filter").find("button.btn-close").click
    expect(page).to have_content("Found 3 people in 3 buildings.")
    click_button "Add/edit filters"
    find("#newAttributeFilter select.attribute option[value=wages_or_salary]").select_option

    within("#newAttributeFilter") do
      check "$5,000+"
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 1 person in 1 building.")
  end

  scenario "edits a locality from a census link and applies multiple filters at once", :js do
    localities = create_list(:locality, 2)
    localities.each do |locality|
      building = create(:building, :reviewed, locality:)
      %w[F M].each { |sex| create(:census1900_record, building:, locality:, sex:, reviewed_at: Time.current) }
    end
    first, second = localities
    visit forge_path(people: 1900, s: { locality_id_in: { '0' => first.id } })
    find("#forge-sidebar-right-toggle").click
    click_button "Locality is one of #{first.name}"
    within("#newAttributeFilter") do
      expect(page).to have_checked_field(first.name)
      uncheck first.name
      check second.name
      click_button 'Add another condition'
      within(all('[data-filter-condition]').last) do
        find('select.attribute option[value=sex]').select_option
        check 'Female'
      end
      click_button 'Apply filters'
    end
    expect(page).to have_button("Locality is one of #{second.name}")
    expect(page).to have_css('button[data-edit-scope="sex_in"]', text: 'Female')
    expect(page).to have_content("Found 1 person in 1 building.")
  end

  scenario "finds census race write-ins alongside a selected standard code", :js do
    user = create(:census_taker)
    sign_in user
    locality = create(:locality)
    %w[Portuguese W B unknown].each do |race|
      building = create(:building, :reviewed, locality:)
      create(:census1910_record, building:, locality:, race:, first_name: "Beatrice", last_name: "Foundry",
                                 reviewed_at: Time.current, reviewed_by: user)
    end

    visit forge_path
    find("#forge-sidebar-right-toggle", wait: 10).click
    find("select", text: "Select a year to search").find("option", text: "1910", exact_text: true).select_option
    click_button "Add/edit filters"
    find("#newAttributeFilter select.attribute option[value=race]").select_option

    within("#newAttributeFilter") do
      check "Other"
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 1 person in 1 building.")
    find("#map .leaflet-overlay-pane path.leaflet-interactive").click
    within(".forge-record-overlay[open]") do
      find('[role="tab"]', text: "Residents", exact_text: true).click
      expect(page).to have_content("Foundry, Beatrice")
      find('button[aria-label="Close"]').click
    end

    find('button[data-edit-scope="race_in"]').click
    within("#newAttributeFilter") do
      check "W - White"
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 2 people in 2 buildings.")
  end

  scenario "filters census buildings and opens the matching building details", :js do
    set_census_publication(1880, public: true)
    set_census_publication(1910, public: true)
    user = create(:census_taker)
    sign_in user
    address = build(:address, house_number: "92", prefix: nil, name: "Foundry", suffix: "St")
    building = create(:building, :reviewed, addresses: [address])
    other_building = create(:building, :reviewed, locality: building.locality, lat: 42.444, lon: -76.492)
    [
      [building, "Foundry", "Beatrice", 1],
      [other_building, "Railway", "Beatrice", 2],
      [building, "Miller", "Eleanor", 3]
    ].each do |home, surname, first_name, line|
      create(
        :census1880_record,
        building: home, locality: home.locality, first_name:, last_name: surname,
        family_id: line.to_s, occupation: "Carpenter", page_number: 1, page_side: "A", line_number: line,
        county: "Tompkins", state: "New York", relation_to_head: "Head", sex: "F", race: "W", enum_dist: "1",
        reviewed_at: Time.current, reviewed_by: user,
      )
    end
    create(:census1910_record, building:, locality: building.locality, first_name: "Eleanor",
                               last_name: "Foundry", reviewed_at: Time.current)

    visit forge_path
    find("#forge-sidebar-right-toggle", wait: 10).click
    find("select", text: "Select a year to search").find("option", text: "1880", exact_text: true).select_option
    click_button "Add/edit filters"
    find("#newAttributeFilter select.attribute").find("option", text: "Last Name", exact_text: true).select_option

    within("#newAttributeFilter") do
      find("input[type=text]").set("Foundry")
      click_button "Apply filters"
    end

    expect(page).to have_content("Found 1 person in 1 building.")
    find("#map .leaflet-overlay-pane path.leaflet-interactive").click
    within(".forge-record-overlay[open]", text: "92 Foundry St") do
      expect(page).to have_css("h2", text: /92 Foundry St/)
      find('[role="tab"]', text: "Residents", exact_text: true).click
      expect(page).to have_css("h5", text: "1880 census", exact_text: true)
      expect(page).to have_no_css("summary", text: "1880 census")
      resident = find_link("Foundry, Beatrice", href: %r{/census/us/1880/\d+\?})
      navigation = Rack::Utils.parse_nested_query(URI.parse(resident[:href]).query).fetch('navigation')
      expect(navigation).to include('results' => '1', 's' => { 'last_name_eq' => 'Foundry' })
      expect(page).to have_no_content("Miller, Eleanor")
      expect(page).to have_no_content("Foundry, Eleanor")
      resident.click
    end
    within_frame(find('.forge-record-overlay iframe[src^="/forge/census/us/1880/"]')) do
      expect(page).to have_css('main.forge-embedded-record', text: 'Beatrice')
      expect(page).to have_no_css('#main-header', visible: :all)
      find_link(href: building_path(building), match: :first).click
    end
    expect(page).to have_css('.forge-record-overlay .forge-overlay-content')
    within('dialog[aria-label="Record details"][open]') do
      find('[role="tab"]', text: 'Residents', exact_text: true).click
      expect(page).to have_link('Foundry, Beatrice')
      expect(page).to have_no_content('Miller, Eleanor')
      expect(page).to have_no_content('Foundry, Eleanor')
      click_button 'Back'
    end
    expect(page).to have_css('.forge-record-overlay iframe[src^="/forge/census/us/1880/"]')
  end

  scenario "selects one jurisdiction when two censuses share a year", :js do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    state = register_state_census

    building = create(:building, :reviewed)
    record = create(:census1940_record, building:, locality: building.locality,
                                       first_name: 'Alice', middle_name: nil, last_name: 'State', reviewed_at: Time.current)
    create(:census1910_record, building:, locality: building.locality, reviewed_at: Time.current)

    visit forge_path(people: 1910)
    find("#forge-sidebar-right-toggle", wait: 10).click
    select = find("select", text: "Select a year to search")
    expect(select.value).to eq(federal.id)
    select.find("option", text: state.name, exact_text: true).select_option
    expect(page).to have_link("View matching records", href: %r{/census/us-ny/1910/search\?})
    click_button "Add/edit filters"
    expect(page).to have_css('#newAttributeFilter select.attribute option[value=wages_or_salary_amount]', visible: :all)
    within("#newAttributeFilter") { click_button "Cancel" }

    expect(page).to have_content("Found 1 person in 1 building.")
    find("#map .leaflet-overlay-pane path.leaflet-interactive").click
    within(".forge-record-overlay[open]") do
      find('[role="tab"]', text: "Residents", exact_text: true).click
      resident = find_link("State, Alice", href: %r{/census/us-ny/1910/#{record.id}\?})
      expect(Rack::Utils.parse_nested_query(URI.parse(resident[:href]).query)).to eq('navigation' => { 'results' => '1' })
    end
  end

  scenario "requests a published XYZ overlay with its revision", :js do
    sign_in create(:administrator)
    visit new_map_overlay_path
    fill_in "map_overlay_name", with: "Published atlas"
    fill_in "map_overlay_year_depicted", with: "1888"
    fill_in "WMS base URL or XYZ tile template", with: xyz_template
    check "map_overlay_active"
    click_button "Save", exact: true
    expect(page).to have_current_path(map_overlays_path)
    overlay = MapOverlay.find_by!(name: "Published atlas")
    expect(overlay.url).to eq(xyz_template)
    visit forge_path
    find("#forge-sidebar-left-toggle", wait: 10).click
    check overlay.name
    expect_xyz_tile("#map .leaflet-historicalMaps-pane")
  end

  scenario "toggles the Ithaca Sanborn overlay and changes its Leaflet opacity", :js do
    name = "1888 Sanborn Fire Insurance Atlas of Ithaca"
    MapOverlay.create!(name: name, year_depicted: 1888, active: true,
           url: "#{wms_endpoint}?request=GetCapabilities&service=WMS&version=1.1.1")

    visit forge_path
    find("#forge-sidebar-left-toggle", wait: 10).click
    check name
    pane = "#map .leaflet-historicalMaps-pane"
    expect_wms_tile(pane)

    within("#forge-left-col .layer", text: name) do
      find("input[type=range]").send_keys(:left)
    end
    expect(page).to have_css(%(#{pane} .leaflet-layer[style*="opacity: 0.99"]), visible: :all)

    uncheck name
    expect(page).to have_no_css("#{pane} .leaflet-layer", visible: :all)
  end

  scenario "filters by blank and populated institution names without a text input", :js do
    user = create(:census_taker)
    sign_in user
    locality = create(:locality)
    [nil, "", "County Almshouse"].each_with_index do |name, index|
      building = create(:building, :reviewed, locality:)
      create(:census1850_record, building:, locality:, page_number: 1, line_number: index + 1,
             county: "Tompkins", state: "New York", first_name: "John", last_name: "Doe",
             family_id: (index + 1).to_s, occupation: "None", institution_name: name, sex: "M", race: "W",
             reviewed_at: Time.current, reviewed_by: user)
    end

    visit forge_path
    find("#forge-sidebar-right-toggle", wait: 10).click
    find("select", text: "Select a year to search").find("option", text: "1850", exact_text: true).select_option
    click_button "Add/edit filters"
    find("#newAttributeFilter select.attribute").find("option", text: "Institution Name", exact_text: true).select_option

    within("#newAttributeFilter") do
      find("select.scope").find("option", text: "is blank", exact_text: true).select_option
      expect(page).to have_no_css("input[type=text]")
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 2 people in 2 buildings.")

    click_button "Institution Name is blank"
    within("#newAttributeFilter") do
      find("select.scope").find("option", text: "is not blank", exact_text: true).select_option
      expect(page).to have_no_css("input[type=text]")
      click_button "Apply filters"
    end
    expect(page).to have_content("Found 1 person in 1 building.")
  end
end
