# frozen_string_literal: true

require "rails_helper"

RSpec.describe "List query search" do
  scenario "switches between the query and filter builder while keeping canonical search filters", :js do
    foundry = create(:building, :reviewed, addresses: [build(:address, name: "Foundry")])
    market = create(:building, :reviewed, addresses: [build(:address, name: "Market")])
    foundry_row = %(#grid a[href^="#{building_path(foundry)}?"])
    market_row = %(#grid a[href^="#{building_path(market)}?"])
    visit buildings_path(s: { street_address_cont: "Foundry" })

    expect(page).to have_field("Search query", with: "address:*Foundry*")
    expect(page).to have_button("Switch to old experience")
    expect(page).to have_css(foundry_row)
    expect(page).to have_no_css(market_row)

    expect(page).to have_no_button("Add/edit filters")
    expect(page).to have_css('[aria-label="Results controls"] button', text: "Columns")
    fill_in "Search query", with: "unknown_field:Market"
    find_field("Search query").send_keys(:enter)
    expect(page).to have_css("#hfql-error[role=alert]", text: /unknown field/i)
    expect(page).to have_css(foundry_row)
    expect(page).to have_no_css(market_row)
    expect(current_search_params.fetch("s")).to eq("street_address_cont" => "Foundry")

    fill_in "Search query", with: "Street Add"
    find("#hfql-suggestions [role=option]", text: "Street Address").click
    expect(page).to have_field("Search query", with: "address:")
    fill_in "Search query", with: "address:*Market*"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_css(market_row)
    expect(page).to have_no_css(foundry_row)
    expect(current_search_params.fetch("s")).to eq("street_address_cont" => "Market")

    click_button "Switch to old experience"
    expect(page).to have_button("Add/edit filters")
    visit page.current_url
    expect(page).to have_button("Switch to query search")
    expect(page).to have_no_field("Search query")
    within "#attribute-filters" do
      expect(page).to have_button('Street Address contains "Market"')
    end

    click_button "Switch to query search"
    expect(page).to have_field("Search query", with: "address:*Market*")
    click_button "Clear search"

    expect(page).to have_css(foundry_row)
    expect(page).to have_css(market_row)
    expect(current_search_params.fetch("s", {})).not_to have_key("street_address_cont")
    expect(page).to have_no_button("Clear search")
  end

  scenario "applies nested Boolean groups and preserves them in the filter builder", :js do
    foundry = create(:building, :reviewed, addresses: [build(:address, name: "Foundry")])
    depot = create(:building, :reviewed, name: "Depot", addresses: [build(:address, name: "Market")])
    store = create(:building, :reviewed, name: "Store", addresses: [build(:address, name: "Market")])
    visit buildings_path

    fill_in "Search query", with: "(address:*Foundry* OR (address:*Market* AND name:Depot))"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_css(%(#grid a[href^="#{building_path(foundry)}?"]))
    expect(page).to have_css(%(#grid a[href^="#{building_path(depot)}?"]))
    expect(page).to have_no_css(%(#grid a[href^="#{building_path(store)}?"]))
    expect(page).to have_css('.ag-header-cell[col-id="name"]')
    groups = current_search_params.dig("s", "g")
    expect(groups).to be_present
    expect(page).to have_field("Search query", with: /Foundry.*OR.*Market.*Depot/)

    click_button "Switch to old experience"
    expect(page).to have_content("Edit grouped filters in query search.")
    click_button "Add/edit filters"
    find("select.attribute").select("Building Name")
    find("select.scope").select("does not contain")
    find('input[name="s[name_not_cont]"]').set("Depot")
    click_button "Apply filters"

    expect(page).to have_content("1 matching record")
    expect(current_search_params.dig("s", "g")).to eq(groups)
  end

  scenario "exposes People fields and validates where model scopes can be used", :js do
    sign_in create(:administrator)
    create(:person, first_name: "Ada", last_name: "Brown", sex: "F")
    create(:person, first_name: "Sam", last_name: "Brown", sex: "M")
    visit people_path

    fill_in "Search query", with: "(name:Brown OR sex:Female)"
    find_field("Search query").send_keys(:enter)
    expect(page).to have_css("#hfql-error", text: "outside parenthesized groups")

    fill_in "Search query", with: "name:Brown AND (sex:Female OR first_name:Alex)"
    find_field("Search query").send_keys(:enter)
    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: "Brown, Ada")
    expect(current_search_params.dig("s", "name_fuzzy_matches")).to eq("Brown")
  end

  scenario "uses readable field names and selects the matching result column", :js do
    brick_id = ConstructionMaterial.for_select.to_h.fetch("Brick")
    brick = create(:building, :reviewed, lining_type_id: brick_id)
    visit buildings_path

    expect(page).to have_no_css('.ag-header-cell[col-id="lining"]')
    fill_in "Search query", with: "lining"
    find("#hfql-suggestions [role=option]", text: /\blining\b/i).click
    expect(page).to have_field("Search query", with: "lining:")
    find("#hfql-suggestions [role=option]", text: "Brick").click
    find_field("Search query").send_keys(:enter)

    expect(page).to have_field("Search query", with: "lining:Brick")
    expect(current_search_params.dig("s", "lining_type_id_in")).to eq([brick_id.to_s])
    expect(page).to have_css('.ag-header-cell[col-id="lining"]')
    expect(page).to have_css(%(#grid a[href^="#{building_path(brick)}?"]))
    expect(page).to have_css('#grid .ag-cell[col-id="lining"]', text: "Brick")
    click_button "Columns", exact: true
    expect(page).to have_checked_field("f_lining")
  end

  scenario "uses fuzzy name search for a bare census name and restores the old URL", :js do
    locality = create(:locality)
    smith = create(:census1910_record, locality:, first_name: "Ada", last_name: "Smith", reviewed_at: Time.current)
    brown = create(:census1910_record, locality:, first_name: "Ada", last_name: "Brown", reviewed_at: Time.current)
    smith_row = %(#grid a[href^="/census/1910/#{smith.id}?"])
    brown_row = %(#grid a[href^="/census/1910/#{brown.id}?"])
    sort = { "0" => { colId: "race", sort: "asc" } }
    visit census_records_path(year: 1910, s: { name_eq: "Smith" }, sort:)

    expect(page).to have_css(smith_row)
    expect(page).to have_no_css(brown_row)
    expect(page).to have_field("Search query", with: "name:Smith")

    fill_in "Search query", with: "name:Smit"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_current_path(/s%5Bname_cont%5D=Smit/)
    expect(page).to have_css(smith_row)
    expect(page).to have_no_css(brown_row)
    expect(current_search_params.fetch("s")).to eq("name_cont" => "Smit")
    expect(current_search_params.dig("sort", "0")).to eq("colId" => "race", "sort" => "asc")
  end

  scenario "combines census ranges with grouped coded values", :js do
    locality = create(:locality)
    records = { "White" => ["W", 25], "Blank" => ["", 30], "Young" => ["W", 18], "Other" => ["B", 35] }
    records.each_with_index do |(last_name, (race, age)), index|
      create(:census1950_record, locality:, page_number: 1, page_side: "A", line_number: index + 1,
             enum_dist: "1", first_name: "Alice", last_name:, family_id: "1", relation_to_head: "Head",
             reviewed_at: Time.current, race:, age:)
    end
    visit census_records_path(year: 1950)

    fill_in "Search query", with: '(race:White,"Left blank" AND age:20..40)'
    find_field("Search query").send_keys(:enter)
    expect(page).to have_content("2 matching records")
    expect(page).to have_css("#grid", text: "White, Alice")
    expect(page).to have_css("#grid", text: "Blank, Alice")
    expect(current_search_params.dig("s", "g", "0", "race_in")).to eq(%w[W blank])
  end

  def current_search_params
    Rack::Utils.parse_nested_query(URI.parse(page.current_url).query)
  end
end
