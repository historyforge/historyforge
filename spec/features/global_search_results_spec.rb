# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search result layout', :js, browser_human_check: true do
  scenario 'only results with photographs reserve space on the right at desktop and phone widths' do
    browser = page.driver.browser
    person = create(:person, first_name: 'Frank', last_name: 'Spencer', description: 'Played in local parades.')
    create(:person, first_name: 'James', last_name: 'Robinson', description: 'Organized local parades.')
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
      expect(image.rect.x).to be >= illustrated.find('h2').rect.x + illustrated.find('h2').rect.width
      expect(plain.find('h2').rect.width).to eq(plain.rect.width)
      expect(plain.find('h2').rect.x).to eq(illustrated.find('h2').rect.x)
      expect(page.evaluate_script('document.documentElement.scrollWidth')).to be <= width
    end
  ensure
    browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
