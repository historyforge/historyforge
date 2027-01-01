# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Copying record citations', :js do
  scenario 'a reader can change styles and copy the displayed person and building references' do
    person = create(:person, first_name: 'Ada', last_name: 'March')
    building = create(:building, :reviewed, name: 'Lane & Sons')
    browser = page.driver.browser
    visit person_path(person)
    origin = page.evaluate_script('window.location.origin')
    browser.execute_cdp('Browser.grantPermissions', origin:, permissions: %w[clipboardReadWrite clipboardSanitizedWrite])

    find('summary', text: 'Cite this person record').click
    date = page.evaluate_script("new Intl.DateTimeFormat('en-US', {dateStyle: 'long'}).format(new Date())")
    copy_reference("“Ada March.” Accessed #{date}.")
    click_button 'MLA 9'
    copy_reference('“Ada March.”')

    visit building_path(building)
    find('summary', text: 'Cite this building record').click
    click_button 'APA 7'
    copy_reference('Lane & Sons [Building record]. (n.d.).')
  ensure
    browser.execute_cdp('Browser.resetPermissions')
  end

  def copy_reference(expected)
    within('.record-citations .tab-pane.active') do
      source = find('[data-target="clipboard.source"]', text: expected).text
      click_button 'Copy citation'
      expect(page).to have_css('[role="status"]', text: 'Citation copied.')
      expect(page.evaluate_async_script('navigator.clipboard.readText().then(arguments[0])')).to eq(source)
    end
  end
end
