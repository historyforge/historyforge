# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'People name conditions', :js do
  scenario 'a second first-name condition defaults to an unused comparison' do
    create(:person, first_name: 'Elizabeth', last_name: 'West')
    visit people_path
    click_button 'Add/edit filters'
    find('select.attribute').select('First Name')
    fill_in 's[names_first_name_eq]', with: 'Elizabeth'
    click_button 'Add another condition'
    within(all('[data-filter-condition]').last) do
      find('select.attribute').select('First Name')
      expect(page).to have_css('select.scope option:disabled', text: 'equals', visible: :all)
      fill_in 's[names_first_name_cont]', with: 'liz'
    end
    click_button 'Apply filters'
    expect(page).to have_link('West, Elizabeth')
    expect(page).to have_css('#attribute-filters .attribute-filter', text: 'First Name', count: 2)
  end

  scenario 'an ending can be chosen first when only the outer letters are legible' do
    %w[West Wiest Wust Westley East].each { |name| create(:person, first_name: 'Elizabeth', last_name: name) }
    visit people_path
    click_button 'Add/edit filters'
    find('select.attribute').select('Last Name')
    find('select.scope').select('ends with')
    fill_in 's[names_last_name_end]', with: 'St'
    click_button 'Add another condition'
    within(all('[data-filter-condition]').last) do
      find('select.attribute').select('Last Name')
      find('select.scope').select('starts with')
      fill_in 's[names_last_name_start]', with: 'W'
    end
    click_button 'Apply filters'
    expect(page).to have_css('.results-count', exact_text: '3 matching records')
    %w[West Wiest Wust].each { |name| expect(page).to have_link("#{name}, Elizabeth") }
  end

  scenario 'a surname can start and end with known letters in the same recorded spelling' do
    create(:person, first_name: 'Anna', last_name: 'Vandemark')
    alias_match = create(:person, first_name: 'Ella', last_name: 'Smith')
    alias_match.names.create!(first_name: 'Ella', last_name: 'Van Der Mark')
    split = create(:person, first_name: 'John', last_name: 'Van Buren')
    split.names.create!(first_name: 'John', last_name: 'Mark')

    visit people_path
    click_button 'Add/edit filters'
    find('select.attribute').select('Last Name')
    find('select.scope').select('starts with')
    fill_in 's[names_last_name_start]', with: 'Van'
    click_button 'Add another condition'
    within(all('[data-filter-condition]').last) do
      expect(page).to have_css('select.attribute option[value="names_last_name"]:enabled', visible: :all)
      find('select.attribute').select('Last Name')
      expect(page).to have_css('select.scope option:disabled', text: 'starts with', visible: :all)
      find('select.scope').select('ends with')
      fill_in 's[names_last_name_end]', with: 'Mark'
    end
    click_button 'Apply filters'
    expect(page).to have_css('.results-count', exact_text: '2 matching records')
    expect(page).to have_link('Vandemark, Anna')
    expect(page).to have_link('Van Der Mark, Ella')
    expect(page).to have_css('.ag-cell[col-id="see_name"]', text: 'Smith, Ella')

    click_button 'Add/edit filters'
    expect(page).to have_field('s[names_last_name_start]', with: 'Van')
    expect(page).to have_field('s[names_last_name_end]', with: 'Mark')
    start = find('input[name="s[names_last_name_start]"]').ancestor('[data-filter-condition]')
    start.find('[data-remove-condition]').click
    expect(page).to have_css('select.scope option:enabled', text: 'starts with', visible: :all)
    click_button 'Apply filters'
    expect(page).to have_link('Mark, John')
  end
end
