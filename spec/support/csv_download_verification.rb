# frozen_string_literal: true

RSpec.shared_context 'CSV download verification' do
  let(:csv_token) { 'download-token-' * 10 }
  let(:csv_recaptcha_reply) { { 'success' => true, 'score' => 0.9, 'action' => 'csv_download' } }

  before do
    allow(AppConfig).to receive(:[]).and_call_original
    allow(AppConfig).to receive(:[]).with(:recaptcha_site_key).and_return('test-site-key')
    allow(AppConfig).to receive(:[]).with(:recaptcha_secret_key).and_return('test-secret-key')
    allow(Recaptcha).to receive(:skip_env?).and_return(false)
    allow(Recaptcha).to receive(:api_verification_free)
      .with(hash_including('response' => csv_token, 'secret' => 'test-secret-key'), any_args)
      .and_return(csv_recaptcha_reply)
  end

  def download_csv(path, **query)
    get path, params: query
    follow_redirect! while response.redirect?
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    form = Nokogiri::HTML(response.body).at_css('form[data-controller="csv-download"]')
    status_cookie = form.at_css('input[name="csv_download_status_cookie"]')['value']
    expect(response.cookies).not_to have_key(status_cookie)
    post form['action'], params: { csv_recaptcha_token: csv_token, csv_download_status_cookie: status_cookie }
    expect(response.cookies[status_cookie]).to eq('ready')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
  end
end
