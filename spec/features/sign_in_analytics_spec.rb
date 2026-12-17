# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sign-in analytics' do
  before do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('GOOGLE_ANALYTICS').and_return(tag_id)
    allow(AppConfig).to receive(:[]).and_call_original
    allow(AppConfig).to receive(:[]).with(:google_analytics).and_return(tag_id)
    page.driver.browser.execute_cdp('Network.enable')
    page.driver.browser.execute_cdp('Network.setBlockedURLs', urls: ['*googletagmanager.com/*'])
  end

  after { page.driver.browser.execute_cdp('Network.disable') }

  def visit_sign_in
    click_link 'Log in'
    expect(page).to have_css('#sign-in-form')
    expect(page).to have_current_path(new_user_session_path)
    expect(page.evaluate_script('typeof window.dataLayer')).to eq('undefined')
  end

  context 'when the installation uses the Tompkins analytics property' do
    let(:tag_id) { 'UA-178700167-1' }

    scenario 'loads the direct GA4 tag and clears it when navigating to sign-in', :js do
      visit root_path
      expect(page).to have_css('script[src*="/gtag/js?id=G-NKBVM5K7R9"]', visible: :all)
      expect(page).to have_no_css('script[src*="/gtm.js"]', visible: :all)
      expect(page.evaluate_script('Array.from(window.dataLayer[1])')).to eq(['config', 'G-NKBVM5K7R9'])
      visit_sign_in
    end
  end

  context 'when the installation uses a Tag Manager container' do
    let(:tag_id) { 'GTM-TEST' }

    scenario 'keeps the configured container and clears it when navigating to sign-in', :js do
      visit root_path
      expect(page).to have_css('script[src*="/gtm.js?id=GTM-TEST"]', visible: :all)
      expect(page.evaluate_script('window.dataLayer[0].event')).to eq('gtm.js')
      visit_sign_in
    end
  end
end
