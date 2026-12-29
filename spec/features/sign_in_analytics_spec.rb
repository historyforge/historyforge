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

  describe 'flash messages', :js do
    def expect_sign_in_flash(level, message)
      expect(page).to have_current_path(new_user_session_path)
      expect(page).to have_css("#alerts .alert-#{level}", text: message)
      expect(page.evaluate_script('typeof window.dataLayer')).to eq('undefined')
      page.refresh
      expect(page).to have_no_css('#alerts .alert')
    end

    def request_instructions(path, user)
      visit path
      fill_in 'user_email', with: user.email
      find('input[type="submit"]').click
    end

    scenario 'shows password reset instructions with Tag Manager' do
      request_instructions(new_user_password_path, create(:active_user))
      expect_sign_in_flash('success', I18n.t('devise.passwords.send_instructions'))
    end

    scenario 'shows unlock instructions' do
      request_instructions(new_user_unlock_path, create(:active_user, locked_at: Time.current))
      expect_sign_in_flash('success', I18n.t('devise.unlocks.send_instructions'))
    end

    scenario 'shows confirmation instructions' do
      request_instructions(new_user_confirmation_path, create(:user, confirmed_at: nil))
      expect_sign_in_flash('success', I18n.t('devise.confirmations.send_instructions'))
    end

    scenario 'shows the sign-in requirement for a protected page' do
      visit root_path
      page.execute_script('Turbo.visit(arguments[0])', my_stuff_users_path)
      expect_sign_in_flash('danger', I18n.t('devise.failure.unauthenticated'))
    end

    scenario 'shows an invalid password alert' do
      visit new_user_session_path
      fill_in 'user_email', with: create(:active_user).email
      fill_in 'user_password', with: 'incorrect'
      find('#sign-in-form input[type="submit"]').click
      expect(page).to have_css('#alerts .alert-danger', text: I18n.t('devise.failure.invalid'))
    end

    context 'without analytics' do
      let(:tag_id) { nil }

      scenario 'shows unlock instructions once' do
        request_instructions(new_user_unlock_path, create(:active_user, locked_at: Time.current))
        expect_sign_in_flash('success', I18n.t('devise.unlocks.send_instructions'))
      end
    end

    context 'with GA4' do
      let(:measurement_id) { 'G-TEST12345' }

      scenario 'shows password reset instructions with GA4' do
        request_instructions(new_user_password_path, create(:active_user))
        expect_sign_in_flash('success', I18n.t('devise.passwords.send_instructions'))
      end

      scenario 'shows the contribution prompt and the sign-in notice on the requested form' do
        user = create(:active_user)
        path = new_person_narrative_path(create(:person))
        visit root_path
        page.execute_script('Turbo.visit(arguments[0])', path)
        expect_sign_in_flash('danger', 'Please sign in or create a HistoryForge account first.')

        fill_in 'user_email', with: user.email
        fill_in 'user_password', with: 'b1g_sekrit'
        find('#sign-in-form input[type="submit"]').click
        expect(page).to have_current_path(path)
        expect(page).to have_css('form#new_narrative')
        expect(page).to have_css('#alerts .alert-success', text: I18n.t('devise.sessions.signed_in'))
        expect(page.evaluate_script('Array.from(window.dataLayer[1])')).to eq(['config', 'G-TEST12345'])
      end
    end
  end

  context 'when the installation configures a GA4 measurement ID' do
    let(:measurement_id) { 'G-TEST12345' }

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
