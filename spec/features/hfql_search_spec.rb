# frozen_string_literal: true

require "rails_helper"

RSpec.describe "List query search" do
  scenario "applies an OR of grouped address and frame filters", :js do
    materials = ConstructionMaterial.for_select.to_h
    locality = create(:locality)
    create(:building, :reviewed, locality:, frame_type_id: materials.fetch("Stone"), addresses: [build(:address, name: "Columbia")])
    create(:building, :reviewed, locality:, frame_type_id: materials.fetch("Brick"), addresses: [build(:address, name: "Market")])
    create(:building, :reviewed, locality:, frame_type_id: materials.fetch("Wood"), addresses: [build(:address, name: "Crescent")])
    create(:building, :reviewed, locality:, frame_type_id: materials.fetch("Stone"), addresses: [build(:address, name: "Crescent")])
    create(:building, :reviewed, locality:, frame_type_id: materials.fetch("Wood"), addresses: [build(:address, name: "Broadway")])
    visit buildings_path
    click_button "Advanced query search"
    expect(page).to have_content("5 matching records")

    fill_in "Search query", with: "((address:*Columbia* OR frame:Brick) OR (frame:Wood address:*Crescent*))"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_current_path(/frame_type_id_in/)
    expect(page).to have_content("3 matching records")
  end

  scenario "matches Buildings by street name without its number, prefix, or suffix", :js do
    match = create(:building, :reviewed, addresses: [build(:address, house_number: "42", prefix: "N", name: "State", suffix: "St")])
    create(:building, :reviewed, addresses: [build(:address, name: "State Line")])
    visit buildings_path
    click_button "Advanced query search"

    fill_in "Search query", with: "street:state"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_content("1 matching record")
    expect(page).to have_css(%(#grid a[href^="#{building_path(match)}?"]))
    expect(current_search_params.dig("s", "street_name_eq")).to eq("state")
  end

  scenario "matches a Census street name independently of the rest of the address", :js, browser_human_check: true do
    create(:census1910_record, street_name: "State", street_house_number: "42", street_suffix: "St", reviewed_at: Time.current)
    create(:census1910_record, street_name: "State Line", reviewed_at: Time.current)
    visit census_records_path(year: 1910)
    click_button "Advanced query search"

    fill_in "Search query", with: "street:State"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_current_path(/street_name_eq/)
    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: "42 State St")
  end

  scenario "restores a multi-word wildcard search with the stars inside the quotes", :js do
    create(:building, :reviewed, addresses: [build(:address, name: "Cayuga Heights")])
    create(:building, :reviewed, addresses: [build(:address, name: "Market")])
    visit buildings_path(s: { street_address_cont: "Cayuga Heights" })
    click_button "Advanced query search"

    expect(page).to have_field("Search query", with: 'address:"*Cayuga Heights*"')
    find_field("Search query").send_keys(:enter)
    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: "Cayuga Heights")
    expect(current_search_params.dig("s", "street_address_cont")).to eq("Cayuga Heights")
  end

  scenario "accepts the first recorded value on Return while suggestions load", :js, browser_human_check: true do
    create(:census1910_record, relation_to_head: "Head", reviewed_at: Time.current)
    visit census_records_path(year: 1910, s: { relation_to_head_eq: "hea" })
    click_button "Advanced query search"
    expect(page).to have_content("0 matching records")
    expect(page).to have_no_button("Refine", exact: true)
    expect(page).to have_no_css("#census-refinements")

    field = find_field("Search query", with: "relation_to_head:hea")
    field.click
    field.send_keys(:enter)
    expect(page).to have_field("Search query", with: "relation_to_head:Head")
    expect(page).to have_content("0 matching records")

    field.send_keys(:enter)
    expect(page).to have_content("1 matching record")
    expect(page).to have_button("Refine", exact: true)
    expect(current_search_params.dig("s", "relation_to_head_eq")).to eq("Head")
  end

  scenario "accepts the only field suggestion with Return and finds recorded values", :js, browser_human_check: true do
    create(:census1910_record, relation_to_head: "Servant", occupation: "Domestic Servant", reviewed_at: Time.current)
    create(:census1910_record, relation_to_head: "Head", occupation: "Carpenter", reviewed_at: Time.current)
    visit census_records_path(year: 1910)
    click_button "Advanced query search"

    field = find_field("Search query")
    field.set("name:Sarah* zzzunmatched")
    field.send_keys(:enter)
    expect(page).to have_field("Search query", with: "name:Sarah* ")

    field.set("name")
    expect(page).to have_css('#hfql-suggestions [role="option"]', minimum: 2)
    field.send_keys(:enter)
    expect(page).to have_field("Search query", with: "name:")

    field.set("relat")
    expect(page).to have_css('#hfql-suggestions [role="option"]', text: /relation to head/i)
    field.send_keys(:enter)
    expect(page).to have_field("Search query", with: "relation_to_head:")
    field.send_keys("Serv")
    find('#hfql-suggestions [role="option"]', text: "Servant", exact_text: true).click
    field.send_keys(:enter)

    expect(page).to have_content("1 matching record")
    expect(current_search_params.dig("s", "relation_to_head_eq")).to eq("Servant")

    click_button "Clear search"
    expect(page).to have_content("2 matching records")
    expect(page).to have_field("Search query", with: "")
    field = find_field("Search query")
    field.set("occupation:")
    expect(page).to have_text("Type or pick values. Separate typed values with commas.")
    expect(page).to have_no_css('#hfql-suggestions [role="option"]', text: /in the list/)
    field.set("occupation:Serv")
    find('#hfql-suggestions [role="option"]', text: "Domestic Servant", exact_text: true).click
    find('#hfql-suggestions [role="option"]', text: "Carpenter", exact_text: true).click
    expect(page).to have_field("Search query", with: 'occupation:"Domestic Servant",Carpenter')
    field.send_keys(:enter)
    expect(page).to have_current_path(/occupation_eq_any/)
    expect(page).to have_content("2 matching records")
    expect(current_search_params.dig("s", "occupation_eq_any")).to eq(["Domestic Servant", "Carpenter"])

    fill_in "Search query", with: '-occupation:"domestic servant"'
    find_field("Search query").send_keys(:enter)
    expect(page).to have_current_path(/occupation_not_eq_all/)
    expect(page).to have_css("#grid", text: "Carpenter")
    expect(page).to have_no_css("#grid", text: "Domestic Servant")

    fill_in "Search query", with: 'occupation:"Domestic Servant",Carpenter'
    find_field("Search query").send_keys(:enter)
    expect(page).to have_content("2 matching records")
    expect(current_search_params.dig("s", "occupation_eq_any")).to eq(["Domestic Servant", "Carpenter"])
  end

  scenario "matches the beginning of a full Census name with a trailing wildcard", :js, browser_human_check: true do
    create(:census1910_record, first_name: "Sarah", last_name: "Smith", reviewed_at: Time.current)
    create(:census1910_record, first_name: "Ada", last_name: "Sarah", reviewed_at: Time.current)
    visit census_records_path(year: 1910)
    click_button "Advanced query search"

    fill_in "Search query", with: "name:Sarah* )"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: /Smith, Sarah/)
    expect(current_search_params.dig("s", "name_start")).to eq("Sarah")
  end

  scenario "adds a Census refinement to the query and updates the matching counts", :js, browser_human_check: true do
    create(:census1910_record, last_name: "Smith", pob: "Italy", reviewed_at: Time.current)
    create(:census1910_record, last_name: "Smith", pob: "New York", reviewed_at: Time.current)
    create(:census1910_record, last_name: "Jones", pob: "Italy", reviewed_at: Time.current)
    visit census_records_path(year: 1910, s: { last_name_eq: "Smith" })
    click_button "Advanced query search"

    expect(page).to have_no_css("#census-refinements")
    expect(page).to have_css('[data-refine-toggle][aria-expanded="false"]')
    click_button "Refine", exact: true
    expect(page).to have_css('[data-refine-toggle][aria-expanded="true"]')
    within "#census-refinements" do
      find("summary", text: "Place of Birth").click
      expect(page).to have_no_css('button[aria-label="Add Place of Birth filter: Italy (1)"]')
      find("summary", text: "Place of Birth").click
      find('button[aria-label="Add Place of Birth filter: Italy (1)"]').click
    end

    expect(page).to have_content("1 matching record")
    expect(page).to have_field("Search query", with: /last_name:Smith.*pob:Italy|pob:Italy.*last_name:Smith/)
    within "#census-refinements" do
      expect(page).to have_css('button[aria-label="Remove Place of Birth filter: Italy (1)"] .fa-minus')
      expect(page).to have_no_css('button[aria-label="Add Place of Birth filter: New York (1)"]')
      find('button[aria-label="Remove Place of Birth filter: Italy (1)"]').click
    end
    expect(page).to have_content("2 matching records")
    expect(page).to have_field("Search query", with: "last_name:Smith")
    click_button "Refine", exact: true
    expect(page).to have_css('[data-refine-toggle][aria-expanded="false"]')
    expect(page).to have_no_css("#census-refinements")
  end

  scenario "builds a starts-with query from the field and comparison suggestions", :js, browser_human_check: true do
    create(:census1910_record, last_name: "Smith", reviewed_at: Time.current)
    create(:census1910_record, last_name: "Goldsmith", reviewed_at: Time.current)
    visit census_records_path(year: 1910)
    click_button "Advanced query search"

    field = find_field("Search query")
    field.click
    find('#hfql-suggestions [role="option"]', text: /last name/i).click
    expect(page).to have_text("Choose a comparison or type a value.")
    find('#hfql-suggestions [role="option"]', text: /starts with/i).click
    expect(page).to have_text(/Type a value for Last Name/i)
    field.send_keys("Sm")
    expect(page).to have_field("Search query", with: "last_name:Sm*")
    field.send_keys(:enter)

    expect(page).to have_content("1 matching record")
    expect(current_search_params.dig("s", "last_name_start")).to eq("Sm")
  end

  scenario "switches between the query and filter builder while keeping canonical search filters", :js do
    foundry = create(:building, :reviewed, addresses: [build(:address, name: "Foundry")])
    market = create(:building, :reviewed, addresses: [build(:address, name: "Market")])
    foundry_row = %(#grid a[href^="#{building_path(foundry)}?"])
    market_row = %(#grid a[href^="#{building_path(market)}?"])
    visit buildings_path(s: { street_address_cont: "Foundry" })
    expect(page).to have_button("Add/edit filters")
    expect(page).to have_no_field("Search query")
    click_button "Advanced query search"

    expect(page).to have_field("Search query", with: "address:*Foundry*")
    expect(page).to have_button("Switch to Filter Builder")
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

    click_button "Switch to Filter Builder"
    expect(page).to have_button("Add/edit filters")
    visit page.current_url
    expect(page).to have_button("Advanced query search")
    expect(page).to have_no_field("Search query")
    within "#attribute-filters" do
      expect(page).to have_button('Street Address contains "Market"')
    end

    click_button "Advanced query search"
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
    click_button "Advanced query search"

    fill_in "Search query", with: "(address:*Foundry* OR (address:*Market* AND name:Depot))"
    find_field("Search query").send_keys(:enter)

    expect(page).to have_css(%(#grid a[href^="#{building_path(foundry)}?"]))
    expect(page).to have_css(%(#grid a[href^="#{building_path(depot)}?"]))
    expect(page).to have_no_css(%(#grid a[href^="#{building_path(store)}?"]))
    expect(page).to have_css('.ag-header-cell[col-id="name"]')
    groups = current_search_params.dig("s", "g")
    expect(groups).to be_present
    expect(page).to have_field("Search query", with: /Foundry.*OR.*Market.*Depot/)

    click_button "Switch to Filter Builder"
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
    click_button "Advanced query search"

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
    click_button "Advanced query search"

    expect(page).to have_no_css('.ag-header-cell[col-id="lining"]')
    fill_in "Search query", with: "lining"
    find("#hfql-suggestions [role=option]", text: /\blining\b/i).click
    expect(page).to have_field("Search query", with: "lining:")
    find("#hfql-suggestions [role=option]", text: "Brick").click
    find_field("Search query").send_keys(:enter)

    expect(page).to have_current_path(/lining_type_id_in/)
    expect(page).to have_field("Search query", with: "lining:Brick")
    expect(current_search_params.dig("s", "lining_type_id_in")).to eq([brick_id.to_s])
    expect(page).to have_css('.ag-header-cell[col-id="lining"]')
    expect(page).to have_css(%(#grid a[href^="#{building_path(brick)}?"]))
    expect(page).to have_css('#grid .ag-cell[col-id="lining"]', text: "Brick")
    click_button "Columns", exact: true
    expect(page).to have_checked_field("f_lining")
  end

  scenario "searches for my recent records and clears the creation filters", :js do
    user = create(:administrator)
    sign_in user
    create(:person, first_name: "Ada", last_name: "Recent", created_by_id: user.id, created_at: 10.days.ago)
    create(:person, first_name: "Ada", last_name: "Older", created_by_id: user.id, created_at: 40.days.ago)
    create(:person, first_name: "Ada", last_name: "Other", created_at: 10.days.ago)
    visit people_path
    click_button "Advanced query search"

    fill_in "Search query", with: "created_by:me created_at:last30"
    find_field("Search query").send_keys(:enter)
    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: "Recent, Ada")
    expect(find_field("Search query").value.split).to match_array(%w[created_by:me created_at:last30])

    click_button "Clear search"
    expect(page).to have_content("3 matching records")
  end

  scenario "starts a new search when a quick filter is active outside the query", :js do
    sign_in create(:administrator)
    visit buildings_path(scope: "unpeopled")
    click_button "Advanced query search"

    within "#hfql-other-filters" do
      expect(page).to have_content("Other filters are active outside this query.")
      click_link "Start new search"
    end

    expect(page).to have_current_path(buildings_path)
    expect(page).to have_no_css("#hfql-other-filters")
  end

  scenario "selects another creator by name without entering an ID", :js do
    sign_in create(:administrator)
    creator = create(:active_user, login: "canal_reviewer", full_name: "Alex Rivers")
    create(:person, first_name: "Ada", last_name: "Selected", created_by_id: creator.id)
    create(:person, first_name: "Ada", last_name: "Other")
    visit people_path
    click_button "Advanced query search"

    fill_in "Search query", with: "created_by:"
    within "#hfql-suggestions" do
      expect(page).to have_text("Type a name to find a creator.")
      expect(page).to have_css('[role="option"]', text: "My records", count: 1)
      expect(page).to have_css('[role="option"]', count: 1)
    end
    fill_in "Search query", with: "created_by:Alex Riv"
    find('#hfql-suggestions [role="option"]', text: "Alex Rivers").click
    expect(find_field("Search query").value).to include("canal_reviewer")
    find_field("Search query").send_keys(:enter)

    expect(page).to have_content("1 matching record")
    expect(page).to have_css("#grid", text: "Selected, Ada")
    expect(page).to have_field("Search query", with: "created_by:canal_reviewer")
    expect(current_search_params.dig("s", "creator_id")).to eq(creator.id.to_s)
  end

  scenario "uses fuzzy name search for a bare census name and restores the old URL", :js, browser_human_check: true do
    locality = create(:locality)
    smith = create(:census1910_record, locality:, first_name: "Ada", last_name: "Smith", reviewed_at: Time.current)
    brown = create(:census1910_record, locality:, first_name: "Ada", last_name: "Brown", reviewed_at: Time.current)
    smith_row = %(#grid a[href^="/census/us/1910/#{smith.id}?"])
    brown_row = %(#grid a[href^="/census/us/1910/#{brown.id}?"])
    sort = { "0" => { colId: "race", sort: "asc" } }
    visit census_records_path(year: 1910, s: { name_eq: "Smith" }, sort:)
    click_button "Advanced query search"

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

  scenario "combines census ranges with grouped coded values", :js, browser_human_check: true do
    locality = create(:locality)
    records = { "White" => ["W", 25], "Blank" => ["", 30], "Young" => ["W", 18], "Other" => ["B", 35] }
    records.each_with_index do |(last_name, (race, age)), index|
      create(:census1950_record, locality:, page_number: 1, page_side: "A", line_number: index + 1,
             enum_dist: "1", first_name: "Alice", last_name:, family_id: "1", relation_to_head: "Head",
             reviewed_at: Time.current, race:, age:)
    end
    visit census_records_path(year: 1950)
    click_button "Advanced query search"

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
