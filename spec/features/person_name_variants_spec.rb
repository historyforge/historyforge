# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person name variants' do
  scenario 'adds a first and last name variant in the browser and removes only that variant', :js do
    editor = create(:active_user)
    editor.add_role(Role.find_by(name: 'person record editor'))
    sign_in editor
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh', sex: 'F')
    existing = person.names.create!(first_name: 'Sophia', last_name: 'Marsh')
    alternate = 'Sophie March'
    detail_row = 'table[aria-label="Person details"] tr'
    name_rows = '.nested-form-items .nested-form-item:not(.removed)'

    visit edit_person_path(person)
    click_button 'Add alternate, additional, or historical name for this person'
    within(all(name_rows, count: 2).last) do
      fill_in 'Variant First Name', with: 'Sophie'
      fill_in 'Variant Last Name', with: 'March'
    end
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page).to have_current_path(person_path(person))
    expect(page).to have_css('h1', text: 'Sophie June Marsh')
    row = find(detail_row, text: 'Also recorded as')
    expect(row).to have_text(alternate)
    expect(row).to have_text(existing.name)

    visit edit_person_path(person)
    row_to_remove = find(name_rows) { |row| row.has_field?('Variant Last Name', with: 'March', wait: 0) }
    within(row_to_remove) { find('button[aria-label="Remove name variant"]').click }
    expect(page).to have_css(name_rows, count: 1)
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page).to have_current_path(person_path(person))
    expect(page).to have_css('h1', text: 'Sophie June Marsh')
    row = find(detail_row, text: 'Also recorded as')
    expect(row).to have_text(existing.name)
    expect(row).to have_no_text(alternate)
    expect(person.reload.names.map(&:name)).to contain_exactly('Sophie June Marsh', existing.name)
  end

  scenario 'keeps the submitted variant available to correct after a duplicate error', :js do
    sign_in create(:administrator)
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell', sex: 'F')
    person.names.create!(first_name: 'Blanche', last_name: 'Turk')
    name_rows = '.nested-form-items .nested-form-item:not(.removed)'

    visit edit_person_path(person)
    click_button 'Add alternate, additional, or historical name for this person'
    within(all(name_rows, count: 2).last) do
      fill_in 'Variant First Name', with: 'Blanche'
      fill_in 'Variant Last Name', with: 'Stillwell'
    end
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page).to have_text('A name variant has the same first and last name as the preferred name or another variant.')
    within(all(name_rows, count: 2).last) do
      expect(page).to have_field('Variant First Name', with: 'Blanche')
      expect(page).to have_field('Variant Last Name', with: 'Stillwell')
      fill_in 'Variant Last Name', with: 'Stillman'
    end
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page).to have_current_path(person_path(person))
    expect(person.reload.names.map(&:name)).to contain_exactly('Blanche I Stillwell', 'Blanche Stillman', 'Blanche Turk')
  end

  scenario 'does not duplicate a preferred name after a validation error and retry', driver: :rack_test do
    sign_in create(:administrator)
    person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh')
    preferred = person.names.sole
    variant = person.names.create!(first_name: 'Sophia', last_name: 'Marsh')
    visit edit_person_path(person)
    fill_in 'First Name', with: ''
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page.status_code).to eq(422)
    expect(find_field('First Name', exact: true).value).to be_blank
    fill_in 'First Name', with: 'Sophie'
    within('.form-actions') { click_button 'Save', exact: true }

    expect(page).to have_current_path(person_path(person))
    expect(person.reload.names.ids).to match_array([preferred.id, variant.id])
  end
end
