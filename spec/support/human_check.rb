# frozen_string_literal: true

# Exercise the real reCAPTCHA adapter and session. Only the Google API is stubbed.
RSpec.shared_context 'Human check provider' do
  let(:human_token) { 'human-check-token-' * 10 }
  let(:human_reply) { { 'success' => true, 'score' => 0.9, 'action' => 'human_check' } }

  before do
    allow(AppConfig).to receive(:[]).and_call_original
    allow(AppConfig).to receive(:[]).with(:recaptcha_site_key).and_return('test-site-key')
    allow(AppConfig).to receive(:[]).with(:recaptcha_secret_key).and_return('test-secret-key')
    allow(Recaptcha).to receive(:skip_env?).and_return(false)
    allow(Recaptcha).to receive(:api_verification_free)
      .with(hash_including('response' => human_token, 'secret' => 'test-secret-key'), any_args)
      .and_return(human_reply)
  end
end

RSpec.shared_context 'Verified visitor' do
  include_context 'Human check provider'

  def verify_visitor(visitor = self)
    visitor.post human_check_path, params: { return_to: census_records_path(year: 1910), human_check_token: human_token }
    expect(visitor.response).to have_http_status(:see_other)
  end

  before { |example| verify_visitor unless example.metadata[:unverified] }
end

RSpec.shared_context 'Browser human check' do
  include_context 'Human check provider'

  before do
    @human_check_script = page.driver.browser.execute_cdp('Page.addScriptToEvaluateOnNewDocument', source: <<~JS).fetch('identifier')
      window.grecaptcha = {
        ready(callback) { callback() },
        execute(siteKey, { action }) {
          if (siteKey !== 'test-site-key' || action !== 'human_check') throw new Error('Unexpected reCAPTCHA request')
          return Promise.resolve(#{human_token.to_json})
        }
      }
    JS
  end

  after do
    page.driver.browser.execute_cdp('Page.removeScriptToEvaluateOnNewDocument', identifier: @human_check_script)
  end
end

RSpec.configure do |config|
  config.include_context 'Browser human check', browser_human_check: true
end
