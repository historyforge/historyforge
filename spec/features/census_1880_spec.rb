# frozen_string_literal: true

require "rails_helper"

RSpec.describe "1880 US Census" do
  scenario "offers census scope to signed-out visitors", :js do
    visit census_records_path(year: 1880)

    click_button "Add/edit filters"
    select "Census scope"

    expect(page).to have_field("s_line_number_eq")
    expect(page).to have_no_css("select.attribute option[value='line_number']", visible: :all)
  end

  scenario "applies and edits the census scope as a group", :js do
    sign_in create(:census_taker)
    visit census_records_path(year: 1880)

    click_button "Add/edit filters"
    select "Census scope"
    %w[ward enum_dist page_number page_side line_number].each do |field|
      expect(page).to have_no_css("select.attribute option[value='#{field}']", visible: :all)
    end
    fill_in "s_ward_eq", with: "2"
    fill_in "s_enum_dist_eq", with: "240"
    fill_in "s_page_number_eq", with: "6"
    select "B", from: "s_page_side_eq"
    fill_in "s_line_number_eq", with: "21"
    click_button "Apply filters"

    expect(page).to have_current_path(/page_side_eq/)
    query = Rack::Utils.parse_nested_query(URI.parse(page.current_url).query)
    expect(query.keys).not_to include("scope")
    expect(query.keys).not_to include("commit")
    filters = query.fetch("s")
    expect(filters).not_to have_key("creation_date_range")
    expect(filters).to include("ward_eq" => "2", "enum_dist_eq" => "240", "page_number_eq" => "6",
                               "page_side_eq" => "B", "line_number_eq" => "21")

    click_button "Add/edit filters"
    select "Census scope"
    expect(page).to have_field("s_page_number_eq", with: "6")
    fill_in "s_enum_dist_eq", with: ""
    click_button "Apply filters"

    expect(page).to have_no_current_path(/enum_dist_eq/)
    expect(page).to have_current_path(/page_side_eq/)
  end

  scenario "choosing an existing building updates the census form", :js do
    locality = create(:locality)
    building = create(:building, :reviewed, locality: locality,
                      addresses: [build(:address, house_number: "405", name: "Tioga", prefix: "N", suffix: "St")])
    sign_in create(:census_taker)
    visit new_census1880_record_path

    fill_in "House No.", with: "405"
    select "N", from: "Prefix"
    fill_in "Street Name", with: "Tio"
    find('[role="option"]', text: 'Tioga', exact_text: true).click
    expect(page).to have_field('Street Name', with: 'Tioga')
    select "St", from: "Suffix", match: :first
    select locality.name, from: "Locality"
    option = find(%(select#building_id option[value="#{building.id}"]))
    option.select_option
    expect(page).to have_no_css(".census_record_ensure_building", visible: true)
  end

  scenario 'generates a person from the Census Manage records menu', :js do
    sign_in create(:administrator)
    record = create(:census1880_record, locality: create(:locality), first_name: 'Beatrice', last_name: 'Brown',
                                       family_id: '1', page_number: 1, page_side: 'A', line_number: 1,
                                       relation_to_head: 'Head', sex: 'F', race: 'W', enum_dist: '1')
    filters = { enum_dist_eq: record.enum_dist, page_number_eq: record.page_number, page_side_eq: record.page_side }
    visit census_search_path(year: 1880, s: filters)

    click_button 'Manage records'
    action = find_link('Make 1 Persons')
    destination = URI.parse(action[:href])
    expect(destination.path).to eq(bulk_person_match_census_records_path(year: 1880))
    expect(Rack::Utils.parse_nested_query(destination.query)).to eq('s' => filters.stringify_keys.transform_values(&:to_s))
    page.accept_confirm { action.click }
    expect(page).to have_content('Person records have been generated for 1 census records.')
    expect(record.reload.person).to be_present
  end

  scenario 'retries an edit and opens the next prefilled sheet after saving', :js do
    transcriber = create(:census_taker)
    sign_in transcriber
    attributes = { locality: create(:locality), first_name: 'Beatrice', last_name: 'Brown',
                   family_id: '1', page_number: 1, page_side: 'B', relation_to_head: 'Head',
                   sex: 'F', race: 'W', enum_dist: '1' }
    record = create(:census1880_record, **attributes, line_number: 100, created_by: transcriber)
    visit edit_census_record_path(year: 1880, id: record.id)

    fill_in 'Last Name', with: 'Browne'
    fill_in 'Age', with: '-2'
    select 'In this family', from: 'then'
    find('button[form="edit_census_record"]').click
    expect(page).to have_text('must be greater than or equal to -1')
    expect(page).to have_field('Last Name', with: 'Browne')
    expect(page).to have_select('then', selected: 'In this family')
    expect(record.reload.last_name).to eq('Brown')

    fill_in 'Age', with: '32'
    find('button[form="edit_census_record"]').click
    expect(page).to have_current_path(new_census_record_path(year: 1880), ignore_query: true)
    expect(page).to have_field('Last Name', with: 'Browne')
    expect(page).to have_field('Page', with: '2')
    expect(find_field('Side').value).to eq('A')
    expect(page).to have_field('Line', with: '1')
    expect(record.reload.last_name).to eq('Browne')
  end

  scenario "record life cycle", :js do
    user = create(:census_taker)
    user.add_role Role.find_by(name: "reviewer")

    locality = create(:locality)
    create(:person, first_name: "Sponge", last_name: "Different")

    sign_in user

    visit new_census1880_record_path
    expect(page).to have_content("New 1880 Census Record")

    fill_in "Page", with: "1"
    select "A", from: "Side"
    fill_in "Line", with: "1"
    fill_in "County", with: "Tompkins", match: :first
    fill_in "Place", with: "Ithaca", match: :first
    fill_in "Enum Dist", with: "1"
    fill_in "House No.", with: "405"
    select "N", from: "Prefix"
    fill_in "Street Name", with: "Tioga"
    select "St", from: "Suffix"
    check "Add Building at Address"
    select locality.name, from: "Locality"
    fill_in "Dwelling No.", with: "1"
    fill_in "Family No.", with: "1"

    fill_in "Last Name", with: "Squarepants"
    fill_in "First Name", with: "Spon"
    expect(page).to have_css('[role="option"]', text: "Sponge")
    find_field("First Name").send_keys(:arrow_down, :enter)
    expect(find_field("First Name").value).to eq("Sponge")
    fill_in "Middle Name", with: "Bob"
    fill_in "Title", with: "Dr"
    fill_in "Suffix", with: "III"

    fill_in "Relation to Head", with: "Head"

    choose "W - White", name: "census_record[race]"
    choose "M - Male", name: "census_record[sex]"
    choose "8 - August", name: "census_record[birth_month]"
    fill_in "Age", with: "28"
    fill_in "Age (Months)", with: "5"
    choose "M - Married", name: "census_record[marital_status]"

    fill_in "Place of Birth", with: "New York"
    fill_in "Place of Birth - Father", with: "Ireland"
    fill_in "Place of Birth - Mother", with: "Germany"

    fill_in "Occupation", with: "Turnkey"
    check "Cannot Read"
    check "Cannot Write"
    check "Attended School"

    select "In this family", from: "After saving, add another person:"
    click_on "Save"

    # Make sure it saves and moves on to the next form with the correct fields prefilled
    expect(page).to have_content("New 1880 Census Record")
    expect(find_field("Page").value).to eq "1"
    expect(find_field("Side").value).to eq "A"
    expect(find_field("County").value).to eq "Tompkins"
    expect(find_field("Place", match: :first).value).to eq "Ithaca"
    expect(find_field("Enum Dist").value).to eq "1"
    expect(find_field("Dwelling No.").value).to eq "1"
    expect(find_field("House No.").value).to eq "405"
    expect(find_field("Prefix").value).to eq "N"
    expect(find_field("Street Name").value).to eq "Tioga"
    expect(find_field("Suffix", match: :first).value).to eq "St"
    expect(find_field("Family No.").value).to eq "1"
    expect(find_field("Last Name").value).to eq "Squarepants"
    expect(find_field("Locality").value).to eq locality.id.to_s

    view_all = find_link("View All")
    scroll_to(view_all, align: :center)
    view_all.click
    expect(page).to have_content "1880 U.S. Census"
    expect(page).to have_content "1 matching record"
    expect(find(".ag-cell", match: :first)).to have_content("Squarepants")
    # This tests that the record is marked unreviewed but mysteriously stopped working in the test
    # but not in reality.
    # expect(find('span.badge.badge-success')).to have_content('NEW')

    click_on "Squarepants III, Sponge Bob Dr"
    expect(page).to have_content "Squarepants III, Sponge Bob Dr"
    click_on "Edit"
    expect(page).to have_content "Census Scope"
    expect(find_field("Last Name").value).to eq("Squarepants")
    record = Census1880Record.find_by!(last_name: 'Squarepants')
    fill_in "Last Name", with: "Roundpants"
    click_on "Save", match: :first
    expect(page).to have_current_path(census_record_path(year: 1880, id: record.id), ignore_query: true)
    expect(page).to have_css('h1', text: 'Roundpants')
    expect(record.reload).not_to be_reviewed

    # Now review the record
    page.accept_confirm do
      click_on "Review"
    end
    expect(page).to have_content "Reviewed by #{user.login} on"

    select 'In this family', from: 'continuation'
    expect { click_button 'Add another' }.not_to change(Census1880Record, :count)
    expect(page).to have_current_path(new_census_record_path(year: 1880), ignore_query: true)
    expect(page).to have_field('Last Name', with: 'Roundpants')
    expect(page).to have_field('Line', with: '2')
  end
end
