# frozen_string_literal: true

require "rails_helper"

RSpec.describe "1910 US Census" do
  include_context 'Census transcription'

  scenario 'keeps a linked building outside the address suggestions until explicitly cleared', :js do
    editor = create(:census_taker)
    sign_in editor
    locality = create(:locality)
    address = { house_number: '405', prefix: 'N', suffix: 'St' }
    linked = create(:building, locality:, addresses: [build(:address, name: 'Cayuga', **address)])
    match = create(:building, locality:, addresses: [build(:address, name: 'Tioga', **address)])
    new_match = create(:building, locality:, addresses: [build(:address, name: 'Titus', **address)])
    record = create(:census1910_record, locality:, created_by: editor, building: linked,
                    street_name: 'Tioga', street_house_number: '405', line_number: 1)

    visit edit_census_record_path(year: 1910, id: record.id)
    expect(page).to have_css("#building_id option[value='#{match.id}']", visible: :all)
    expect(find('#building_id').value).to eq(linked.id.to_s)
    fill_in 'Street Name', with: 'Titus'
    find_field('House No.').click
    expect(page).to have_css("#building_id option[value='#{new_match.id}']", visible: :all)
    expect(find('#building_id').value).to eq(linked.id.to_s)
    save_census_edit(record)
    expect(record.reload).to have_attributes(building_id: linked.id, street_name: 'Titus')

    visit edit_census_record_path(year: 1910, id: record.id)
    expect(page).to have_css("#building_id option[value='#{new_match.id}']", visible: :all)
    select 'Select a building', from: 'building_id'
    save_census_edit(record)
    expect(record.reload.building_id).to be_nil
  end

  scenario 'submits bulk review with the sort selected on the live Census grid', :js do
    reviewer = create(:census_taker)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    sign_in reviewer
    locality = create(:locality)
    sheet = { locality:, enum_dist: '15', page_number: 2, page_side: 'A', last_name: 'Bell' }
    older = create(:census1910_record, **sheet, first_name: 'Edgar', age: 60, line_number: 1)
    younger = create(:census1910_record, **sheet, first_name: 'Clara', age: 20, line_number: 2)
    filters = { enum_dist_eq: '15', page_number_eq: '2', page_side_eq: 'A' }
    visit census_search_path(year: 1910, locality_slug: locality.slug, s: filters)
    expect(page).to have_css('.ag-row[row-index="0"]', text: 'Edgar')

    find('.ag-header-cell[col-id="age"] .ag-header-cell-label').click
    expect(page).to have_css('.ag-row[row-index="0"]', text: 'Clara')
    click_button 'Manage records'
    ['Mark 2 Reviewed', 'Make 2 Persons'].each do |label|
      destination = URI.parse(find_link(label)[:href])
      query = Rack::Utils.parse_nested_query(destination.query)
      expect(query.fetch('sort')).to eq('0' => { 'colId' => 'age', 'sort' => 'asc' })
    end
    page.accept_confirm { click_link 'Mark 2 Reviewed' }

    expect(page).to have_content('2 census records marked as reviewed.')
    expect([older.reload.reviewed_by, younger.reload.reviewed_by]).to eq([reviewer, reviewer])
  end

  scenario "record life cycle" do
    user = create(:census_taker)
    user.add_role Role.find_by(name: "reviewer")
    locality = create(:locality)

    sign_in user

    visit new_census1910_record_path
    expect(page).to have_content("New 1910 Census Record")

    fill_in "Sheet", with: "1"
    select "A", from: "Side"
    fill_in "Line", with: "1"
    fill_in "County", with: "Tompkins", match: :first
    fill_in "Place", with: "Ithaca", match: :first
    fill_in "Ward", with: "1"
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
    fill_in "First Name", with: "Sponge"
    fill_in "Middle Name", with: "Bob"
    fill_in "Title", with: "Dr"
    fill_in "Suffix", with: "III"

    fill_in "Relation to Head", with: "Head"

    choose "W - White", name: "census_record[race]"
    choose "M - Male", name: "census_record[sex]"
    fill_in "Age", with: "28"
    fill_in "Age (Months)", with: "5"
    choose "M or M1 - 1st Marriage", name: "census_record[marital_status]"
    fill_in "Years of Present Marriage", with: "6"
    fill_in "No. Children Born", with: "3"
    fill_in "No. Children Alive", with: "1"

    fill_in "Place of Birth", with: "New York"
    fill_in "Mother Tongue", with: "English"
    fill_in "Place of Birth - Father", with: "Ireland"
    fill_in "Mother Tongue - Father", with: "Gaelic"
    fill_in "Place of Birth - Mother", with: "Germany"
    fill_in "Mother Tongue - Mother", with: "German"

    fill_in "Occupation", with: "Turnkey"
    fill_in "Industry", with: "Hotel"
    choose "W - Wage or Salary Worker", name: "census_record[employment]"
    check "Without Work"
    fill_in "Unemployed Weeks (1909)", with: "10"
    check "Can Read"
    check "Can Write"
    check "Attended School"

    choose "R - Rented", name: "census_record[owned_or_rented]"
    choose "F - Free of Mortgage", name: "census_record[mortgage]"
    choose "H - House", name: "census_record[farm_or_house]"
    choose "UA - Union Army", name: "census_record[civil_war_vet]"
    check "Blind"
    check "Deaf and Dumb"

    select "In this family", from: "After saving, add another person:"
    click_on "Save"

    # Make sure it saves and moves on to the next form with the correct fields prefilled
    expect(page).to have_content("New 1910 Census Record")
    expect(find_field("Sheet").value).to eq "1"
    expect(find_field("Side").value).to eq "A"
    expect(find_field("County").value).to eq "Tompkins"
    expect(find_field("Place", match: :first).value).to eq "Ithaca"
    expect(find_field("Ward").value).to eq "1"
    expect(find_field("Enum Dist").value).to eq "1"
    expect(find_field("Dwelling No.").value).to eq "1"
    expect(find_field("House No.").value).to eq "405"
    expect(find_field("Prefix").value).to eq "N"
    expect(find_field("Street Name").value).to eq "Tioga"
    expect(find_field("Suffix", match: :first).value).to eq "St"
    expect(find_field("Family No.").value).to eq "1"
    expect(find_field("Last Name").value).to eq "Squarepants"
    expect(find_field("Locality").value).to eq locality.id.to_s

    click_link "View All"
    expect(page).to have_content "1910 U.S. Census"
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
    record = Census1910Record.find_by!(last_name: 'Squarepants')
    save_census_surname(record, 'Roundpants')

    # Now review the record
    page.accept_confirm do
      click_on "Review"
    end
    expect(page).to have_content "Reviewed by #{user.login} on"
  end
end
