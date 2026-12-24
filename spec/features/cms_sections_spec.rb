# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'CMS page sections', type: :feature do
  scenario 'builds each media section from an inert template with indexed fields' do
    sign_in create(:administrator)
    cms_page = Cms::Page.create!(title: 'Media', url_path: '/test-media')
    visit edit_cms_page_path(cms_page)

    %w[picture document audio embed].each do |type|
      expect(page).to have_css("template#new_#{type}_fields", visible: :all)
      find('#add-section .dropdown-toggle').click
      accept_prompt(with: type) { find("#add-#{type}-button").click }
      within('.page-section.active') do
        expect(page).to have_field('Human name', with: type)
        expect(page).to have_no_css('[name*="new_widgets"], [id*="new_widgets"], [for*="new_widgets"]', visible: :all)
      end
    end
  end

  scenario 'adds independent rich text sections and displays administrative names literally' do
    sign_in create(:administrator)
    cms_page = Cms::Page.create!(title: 'Sections', url_path: '/sections')
    visit edit_cms_page_path(cms_page)

    sections = { 'First <b>section</b>' => 'First paragraph', 'Second' => 'Second paragraph' }
    sections.each do |name, body|
      find('#add-section .dropdown-toggle').click
      accept_prompt(with: name) { find('#add-text-button').click }
      within('.page-section.active') do
        expect(page).to have_css('h3', text: name)
        expect(page).to have_no_css('h3 b')
        find('trix-editor').set(body)
      end
    end

    click_button 'Save & Edit'
    expect(page).to have_content('Successfully updated page')
    expect(cms_page.widgets.reload.to_h { |widget| [widget.human_name, widget.html.to_plain_text] }).to eq(sections)
  end
end
