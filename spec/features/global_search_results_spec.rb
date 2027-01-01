# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search result layout', :js, browser_human_check: true do
  scenario 'a visitor jumps between pages with Go or Enter and keeps a partial-name search' do
    Person.insert_all!(Array.new(2_001) { |i| { first_name: "Resident#{i}", last_name: 'Hawthorn' } })
    GlobalSearch::Maintenance.new('person').rebuild
    browser = page.driver.browser
    browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 900, deviceScaleFactor: 1, mobile: true)
    visit global_search_path(q: 'Hawth', filter: 'person', partial: 'names', page: 2)
    expect(page).to have_field('Page', with: '2')
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to be <= 390
    fill_in 'Page', with: '102'
    click_button 'Go'
    expect(page).to have_css('#search-page:invalid')
    fill_in 'Page', with: '101'
    click_button 'Go'
    expect(page).to have_css('.public-hit', text: 'Resident2000', count: 1)
    expect(Rack::Utils.parse_query(URI(page.current_url).query)).to include(
      'q' => 'Hawth', 'filter' => 'person', 'partial' => 'names', 'page' => '101'
    )
    browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 1280, height: 900, deviceScaleFactor: 1, mobile: false)
    fill_in 'Page', with: '3'
    find_field('Page').send_keys(:enter)
    expect(page).to have_css('.public-hit', text: 'Resident40 Hawthorn')
    expect(page).to have_field('Page', with: '3')
  ensure
    browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  scenario 'only results with photographs reserve space on the right at desktop and phone widths' do
    browser = page.driver.browser
    person = create(:person, first_name: 'Frank', last_name: 'Spencer', description: 'Played in local parades.')
    description = 'Vice Commander of Tompkins County American Legion, and was organizer of the 1974 Veterans Day ' \
                  'parade. A member of Forest City Lodge of Elks he was also Past Director.'
    create(:person, first_name: 'James', last_name: 'Robinson', birth_year: 1921, pob: 'New York', description:)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(people: [person], caption: 'Band', reviewed_at: Time.current, created_by: create(:user),
                         file: { io: file, filename: 'band.png', content_type: 'image/png' })
    end

    [1280, 390].each do |width|
      browser.execute_cdp('Emulation.setDeviceMetricsOverride', width:, height: 900, deviceScaleFactor: 1, mobile: width < 500)
      visit global_search_path(q: 'parades')
      illustrated = find('.public-hit', text: 'Frank Spencer')
      plain = find('.public-hit', text: 'James Robinson')
      image = illustrated.find('img') { |img| img[:naturalWidth].to_i.positive? }
      expect(image.rect.height).to be <= 90
      heading = illustrated.find('.public-hit-heading').rect
      expect(image.rect.x).to be >= heading.x + heading.width
      expect(plain.find('.public-hit-heading').rect.width).to eq(plain.rect.width)
      title = plain.find('h2').rect
      label = plain.find('.public-hit-type').rect
      expect(label.x).to be >= title.x + title.width
      expect(label.y).to be < title.y + title.height
      details = plain.find('p', text: 'Born').rect
      excerpt = plain.find('.public-hit-passage').rect
      expect(details.y - title.y - title.height).to be_between(0, 6)
      expect(excerpt.y - details.y - details.height).to be_between(0, 6)
      expect(plain.find('h2').rect.x).to eq(illustrated.find('h2').rect.x)
      expect(page.evaluate_script('document.documentElement.scrollWidth')).to be <= width
    end
  ensure
    browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
