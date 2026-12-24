# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Transcribed census work' do
  include CensusPublicationSettings
  include_context 'Census transcription'

  let(:transcriber) do
    create(:census_taker).tap { |user| user.add_role(Role.find_by(name: 'reviewer')) }
  end

  def open_transcription
    set_census_publication(1950, public: true, private: true)
    locality = create(:locality)
    sign_in transcriber
    visit new_census_record_path(year: 1950)
    fill_in 'census_record_page_number', with: '2'
    select 'A', from: 'census_record_page_side'
    fill_in 'census_record_line_number', with: '3'
    fill_in 'census_record_county', with: 'Tompkins'
    fill_in 'city', with: 'Ithaca'
    fill_in 'census_record_enum_dist', with: '1'
    select locality.name, from: 'census_record_locality_id'
    fill_in 'census_record_family_id', with: '1'
    fill_in 'census_record_first_name', with: 'Daisy'
    fill_in 'census_record_last_name', with: 'Drake'
    fill_in 'census_record_relation_to_head', with: 'Head'
    choose 'F - Female', name: 'census_record[sex]'
  end

  def submit_new_transcription
    click_button 'Save', exact: true
    expect(page).to have_css('h1', text: 'Drake, Daisy')
    Census1950Record.find_by!(first_name: 'Daisy', last_name: 'Drake')
  end

  scenario 'keeps punctuation and case through create, edit, review and public display', :js do
    open_transcription
    occupation = 'McIntyre’s "LAB" Assistant'
    industry = 'Rock Salt Co.'
    fill_in 'census_record_occupation', with: occupation
    fill_in 'census_record_industry', with: industry
    choose 'P - Private Employer', name: 'census_record[worker_class]'
    record = submit_new_transcription
    expect(record).to have_attributes(occupation:, industry:, worker_class: 'P')

    click_link 'Edit'
    expect(page).to have_field('census_record_occupation', with: occupation)
    expect(page).to have_field('census_record_industry', with: industry)
    edited_industry = 'Co-op "Night" Shift?'
    fill_in 'census_record_industry', with: edited_industry
    choose 'Left blank', name: 'census_record[worker_class]'
    save_census_edit(record)
    expect(record.reload).to have_attributes(occupation:, industry: edited_industry, worker_class: nil)

    page.accept_confirm { click_link 'Review' }
    expect(page).to have_content("Reviewed by #{transcriber.login} on")
    sign_out transcriber
    visit polymorphic_path(record)
    expect(page).to have_css('.census-record-summary', text: "occupation as “#{occupation}” and industry as “#{edited_industry}”")
  end

  scenario 'saves literal words that other form controls use as blank values', :js do
    open_transcription
    fill_in 'census_record_occupation', with: 'Laborer'
    fill_in 'census_record_industry', with: 'nil'
    fill_in 'census_record_notes', with: 'on'
    record = submit_new_transcription
    expect(record).to have_attributes(industry: 'nil', notes: 'on')

    click_link 'Edit'
    expect(page).to have_field('census_record_industry', with: 'nil')
    expect(page).to have_field('census_record_notes', with: 'on')
    fill_in 'census_record_industry', with: 'on'
    fill_in 'census_record_notes', with: 'nil'
    save_census_edit(record)
    expect(record.reload).to have_attributes(industry: 'on', notes: 'nil')
  end
end
