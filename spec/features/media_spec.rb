# frozen_string_literal: true

require 'rails_helper'
require 'tempfile'
require 'vips'

RSpec.describe 'Media editing', type: :feature do
  before { sign_in create(:administrator) }

  scenario 'uploads a photograph, selects a person by an alternate name, and retains the original' do
    building = create(:building, :reviewed, addresses: [build(:address, name: 'Chamberlain')])
    person = create(:person, first_name: 'Mabel', last_name: 'Smith')
    create(:person_name, person:, first_name: 'Mabel', last_name: 'Quillford')

    Tempfile.create(['warehouse', '.jpg']) do |file|
      image = Vips::Image.black(20, 10).jpegsave_buffer
      file.binmode
      file.write(image)
      file.flush

      visit new_photograph_path
      attach_file 'Upload your photo', file.path
      expect(page).to have_css('#selected-file img')
      click_button 'Next »', match: :first
      fill_in 'Caption', with: 'Canal warehouse'
      click_button 'Next »', match: :first
      within('#building-question') { click_button 'YES' }
      expect(page).to have_css("#building-autocomplete[data-autocomplete-url='#{autocomplete_buildings_path}']")
      fill_in 'building-autocomplete', with: 'Chamberlain'
      find('[role="option"]', text: 'Chamberlain').click
      expect(page).to have_checked_field("photograph_building_ids_#{building.id}")
      click_button 'Next »', match: :first
      within('#person-question') { click_button 'YES' }
      expect(page).to have_css("#person-autocomplete[data-autocomplete-url='#{autocomplete_people_path}']")
      fill_in 'person-autocomplete', with: 'Quillford'
      find('[role="option"]', text: person.name).click
      expect(page).to have_checked_field("photograph_person_ids_#{person.id}")
      2.times { click_button 'Next »', match: :first }
      click_button 'The year'
      find('input[aria-label="Filter choices for Enter the year:"]').set('1940')
      select '1940', from: 'Enter the year:'
      click_button 'Next »', match: :first
      click_button 'Submit'
      expect(page).to have_content('The Photograph has been uploaded and saved.')
      photo = Photograph.order(:id).last
      expect(photo.caption).to eq('Canal warehouse')
      expect(photo.date_year).to eq(1940)
      expect(photo.people).to eq([person])
      expect(photo.buildings).to eq([building])
      expect(photo.file.download).to eq(image)
      photo.file.purge
    end
  end

  scenario 'create and edit a narrative with rich text and source citations' do
    visit new_narrative_path
    find('trix-editor[input="narrative_story_trix_input_narrative"]', visible: true).set('A canal warehouse')
    find('trix-editor[input="narrative_sources_trix_input_narrative"]', visible: true).set('City directory, 1910')
    click_button 'Submit'
    expect(page).to have_content('The Narrative has been uploaded and saved.')
    narrative = Narrative.order(:id).last
    expect(narrative.story.to_plain_text).to include('A canal warehouse')
    visit edit_narrative_path(narrative)
    find('trix-editor', match: :first).set('A railway station')
    click_button 'Submit'
    expect(page).to have_content('The Narrative has been updated.')
    expect(narrative.reload.story.to_plain_text).to include('A railway station')
  end
end
