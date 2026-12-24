# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Bulk updates of census records' do
  scenario 'happy path' do
    user = create(:administrator)
    locality = create(:locality)
    sign_in user

    3.times do
      create(:census1920_record, locality:)
    end

    visit '/census/1920'
    click_button 'Manage records'
    click_on 'Bulk Update'
    expect(page).to have_content('Bulk Updates for 1920')
    expect(page).to have_content('None yet!')
    click_on 'Care to start?'
    expect(page).to have_content 'Start Bulk Update For 1920'
    within('section', text: 'Candidate pool') do
      expect(page).to have_content('Entire census year')
    end
    select 'Family No.', from: 'Field'
    click_on 'Select Field'
    fill_in 'From', with: '1'
    fill_in 'To', with: '2'
    click_on 'Submit'
    expect(page).to have_content('Finalize Bulk Update for 1920')
    expect(page).to have_content "I hereby solemnly swear that I, #{user.name}, understand the consequences of changing these 3 records."
    check 'Confirm that you want to update 3 records.'
    click_on 'Submit'
    expect(page).to have_content('Family No. changed from 1 to 2.')
    expect(page).to have_content('3 Records affected:')
    expect(Census1920Record.where(family_id: 1).count).to eq(0)
    expect(Census1920Record.where(family_id: 2).count).to eq(3)
  end

  scenario 'previews and updates only records from the original filtered locality' do
    user = create(:administrator)
    locality = create(:locality, name: 'North Test Locality')
    other_locality = create(:locality, name: 'South Test Locality')
    matching = create(:census1920_record, locality:, last_name: 'Smith')
    wrong_name = create(:census1920_record, locality:, last_name: 'Jones')
    wrong_locality = create(:census1920_record, locality: other_locality, last_name: 'Smith')
    wrong_family = create(:census1920_record, locality:, last_name: 'Smith', family_id: '9')
    reviewed = create(:census1920_record, locality:, last_name: 'Smith', reviewed_at: Time.current)
    wrong_summary_row = create(:census1920_record, locality:, last_name: 'Smith', sex: 'F')
    sign_in user

    visit census_records_path(year: 1920, locality_slug: locality.slug, s: { last_name_eq: 'Smith' },
                              scope: 'unreviewed', summary_rows: { sex: 'value:Male' })
    click_button 'Manage records'
    click_on 'Bulk Update'
    expect_filtered_candidate_pool(locality)
    click_on 'Start Bulk Update'
    expect(page).to have_link('View applied search filters')
    expect_filtered_candidate_pool(locality)
    select 'Family No.', from: 'Field'
    click_on 'Select Field'
    expect(page).to have_content('Finalize Bulk Update for 1920')
    expect_filtered_candidate_pool(locality)
    edit_path = page.current_path

    visit census_records_path(year: 1920, locality_slug: other_locality.slug)
    visit edit_path
    expect_filtered_candidate_pool(locality)
    within('section', text: 'Candidate pool') do
      expect(page).to have_no_content("Locality: #{other_locality.name}")
    end
    fill_in 'From', with: '1'
    fill_in 'To', with: '2'
    click_on 'Submit'

    expect(page).to have_content('Confirm that you want to update 1 record.')
    expect_filtered_candidate_pool(locality)
    expect(page).to have_content(matching.name)
    expect(matching.reload.family_id).to eq('1')

    check 'Confirm that you want to update 1 record.'
    click_on 'Submit'

    expect(page).to have_content('Family No. changed from 1 to 2.')
    expect_filtered_candidate_pool(locality)
    expect(matching.reload.family_id).to eq('2')
    expect(wrong_name.reload.family_id).to eq('1')
    expect(wrong_locality.reload.family_id).to eq('1')
    expect(wrong_family.reload.family_id).to eq('9')
    expect(reviewed.reload.family_id).to eq('1')
    expect(wrong_summary_row.reload.family_id).to eq('1')
    expect(BulkUpdate.find_by!(user:, year: 1920).records.map(&:record)).to eq([matching])
  end

  scenario 'fills blank Place values within the original census filters' do
    user = create(:administrator)
    locality = create(:locality)
    null_place = create(:census1920_record, locality:, last_name: 'Smith', city: nil)
    empty_place = create(:census1920_record, locality:, last_name: 'Smith', city: nil)
    empty_place.update_column(:city, '') # Simulate stored data that predates blank-to-NULL normalization.
    filled_place = create(:census1920_record, locality:, last_name: 'Smith', city: 'Ithaca')
    outside_search = create(:census1920_record, locality:, last_name: 'Jones', city: nil)
    create(:census1920_record, locality:, last_name: 'Other', city: 'Trumansburg')
    sign_in user

    visit census_records_path(year: 1920, locality_slug: locality.slug, s: { last_name_eq: 'Smith' })
    click_button 'Manage records'
    click_on 'Bulk Update'
    click_on 'Start Bulk Update'
    select 'Place', from: 'Field'
    click_on 'Select Field'

    expect(page).to have_no_content('These records would be affected')
    fill_in 'To', with: 'Trum'
    find('[role="option"]', text: 'Trumansburg', exact_text: true).click
    click_on 'Submit'

    expect(page).to have_content('Confirm that you want to update 2 records.')
    expect([null_place.reload.city, empty_place.reload.city]).to eq([nil, ''])

    check 'Confirm that you want to update 2 records.'
    click_on 'Submit'

    expect(page).to have_content('Place changed from (blank) to Trumansburg.')
    expect([null_place.reload.city, empty_place.reload.city]).to eq(%w[Trumansburg Trumansburg])
    expect(filled_place.reload.city).to eq('Ithaca')
    expect(outside_search.reload.city).to be_nil
  end

  def expect_filtered_candidate_pool(locality)
    within('section', text: 'Candidate pool') do
      expect(page).to have_content(/last name equals Smith/i)
      expect(page).to have_content("Locality: #{locality.name}")
      expect(page).to have_content('Quick filter: Not Reviewed')
      expect(page).to have_content('Sex: Male')
    end
  end
end
