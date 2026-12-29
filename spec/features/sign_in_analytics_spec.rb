# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sign-in analytics' do
  let(:measurement_id) { nil }
  let(:tag_id) { 'GTM-TEST' }

  before do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('GOOGLE_ANALYTICS').and_return(tag_id)
    allow(ENV).to receive(:[]).with('GA4_MEASUREMENT_ID').and_return(measurement_id)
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

  context 'when the installation configures a GA4 measurement ID' do
    let(:measurement_id) { 'G-TEST12345' }

    scenario 'shows the reset instructions notice after returning to sign-in', :js do
      user = create(:administrator)
      visit new_user_password_path
      fill_in 'user_email', with: user.email
      find('input[type="submit"]').click

      expect(page).to have_current_path(new_user_session_path)
      expect(page).to have_css('#alerts .alert-success', text: I18n.t('devise.passwords.send_instructions'))
      expect(page.evaluate_script('typeof window.dataLayer')).to eq('undefined')
    end

    scenario 'uses the direct tag instead of the legacy tag and clears it on sign-in', :js do
      visit root_path
      expect(page).to have_css('script[src*="/gtag/js?id=G-TEST12345"]', visible: :all)
      expect(page).to have_no_css('script[src*="/gtm.js"]', visible: :all)
      expect(page.evaluate_script('Array.from(window.dataLayer[1])')).to eq(['config', 'G-TEST12345'])
      visit_sign_in
    end

    scenario 'loads the direct tag without a legacy setting', :js do
      allow(ENV).to receive(:[]).with('GOOGLE_ANALYTICS').and_return(nil)
      visit root_path
      expect(page.evaluate_script('Array.from(window.dataLayer[1])')).to eq(['config', 'G-TEST12345'])
    end
  end

  context 'when the installation uses a Tag Manager container' do
    scenario 'keeps the configured container and clears it when navigating to sign-in', :js do
      visit root_path
      expect(page).to have_css('script[src*="/gtm.js?id=GTM-TEST"]', visible: :all)
      expect(page.evaluate_script('window.dataLayer[0].event')).to eq('gtm.js')
      visit_sign_in
    end
  end
end
