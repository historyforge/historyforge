# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Passkey registration', type: :feature do
  around do |example|
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  it 'registers a discoverable passkey usable without entering an email address', :js do
    origin = "http://localhost:#{page.server.port}"
    relying_party = WebAuthn::RelyingParty.new(allowed_origins: [origin], name: 'HistoryForge', id: 'localhost')
    allow(WebAuthnHelper).to receive(:relying_party).and_return(relying_party)
    browser = page.driver.browser
    browser.execute_cdp('WebAuthn.enable')
    authenticator = browser.execute_cdp('WebAuthn.addVirtualAuthenticator', options: {
      protocol: 'ctap2', transport: 'internal', hasResidentKey: true,
      hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true
    })
    user = create(:user, :active)
    login_as user, scope: :user
    visit "#{origin}#{users_passkeys_path}"
    dismiss_passkey_prompt
    click_button 'Register Passkey'
    expect(page).to have_text('Registered Passkeys')
    passkey = user.passkeys.reload.sole
    expect(passkey.last_used_at).to be_nil
    credentials = browser.execute_cdp('WebAuthn.getCredentials', authenticatorId: authenticator.fetch('authenticatorId'))
    expect(credentials.fetch('credentials').sole.fetch('isResidentCredential')).to be(true)

    browser.manage.delete_all_cookies
    visit "#{origin}#{new_user_session_path}"
    click_button 'Sign in with passkey'
    expect(page).to have_no_current_path(new_user_session_path)
    expect(passkey.reload.last_used_at).to be_present
    visit "#{origin}#{users_passkeys_path}"
    expect(page).to have_text('Registered Passkeys')
  ensure
    browser.execute_cdp('WebAuthn.disable')
  end
end
