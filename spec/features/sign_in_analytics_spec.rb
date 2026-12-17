# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sign-in analytics' do
  scenario 'clears the analytics runtime when navigating to sign-in', :js do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('GOOGLE_ANALYTICS').and_return('GTM-TEST')
    allow(AppConfig).to receive(:[]).and_call_original
    allow(AppConfig).to receive(:[]).with(:google_analytics).and_return('GTM-TEST')

    browser = page.driver.browser
    browser.execute_cdp('Network.enable')
    browser.execute_cdp('Network.setBlockedURLs', urls: ['*googletagmanager.com/*'])

    visit root_path
    expect(page.evaluate_script('window.dataLayer[0].event')).to eq('gtm.js')

    click_link 'Log in'
    expect(page).to have_css('#sign-in-form')
    expect(page).to have_current_path(new_user_session_path)
    expect(page.evaluate_script('typeof window.dataLayer')).to eq('undefined')
  ensure
    browser&.execute_cdp('Network.disable')
  end
end
