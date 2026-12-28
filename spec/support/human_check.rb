# frozen_string_literal: true

# Exercise the real reCAPTCHA adapter and session. Only the Google API is stubbed.
RSpec.shared_context 'Human check provider' do
  let(:human_token) { 'human-check-token-' * 10 }
  let(:human_reply) { { 'success' => true, 'score' => 0.9, 'action' => 'human_check' } }

  # Unverified GETs deliver a script, never an HTTP redirect or a challenge form.
  def expect_human_handoff(destination, result = response)
    expect(result).to have_http_status(:ok)
    expect(result.media_type).to eq('text/html')
    expect(result.headers['Location']).to be_nil
    expect(result.headers['Cache-Control']).to include('no-store')
    expect(result.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    expect(result.headers['Referrer-Policy']).to eq('same-origin')
    page = result.parsed_body
    expect(page.at_css('meta[name="turbo-visit-control"]')['content']).to eq('reload')
    expect(page.at_css('meta[name="turbo-cache-control"]')['content']).to eq('no-cache')
    expect(page.at_css('noscript').text).to include('JavaScript')
    expect(page.at_css('a')['href']).to eq(new_user_session_path)
    expect(page.css('form, script[src], meta[name="csrf-token"], #main-header')).to be_empty
    path = page.at_css('script[data-check-path]')['data-check-path']
    expect(path).to eq(human_check_path(return_to: destination))
    path
  end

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
