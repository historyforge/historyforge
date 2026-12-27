# frozen_string_literal: true

RSpec.shared_context 'CSV download verification' do
  include_context 'Verified visitor'

  def download_csv(path, **query)
    get path, params: query
    follow_redirect! while response.redirect?
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    form = Nokogiri::HTML(response.body).at_css('form[data-controller="csv-download"]')
    status_cookie = form.at_css('input[name="csv_download_status_cookie"]')['value']
    expect(response.cookies).not_to have_key(status_cookie)
    post form['action'], params: { csv_download_status_cookie: status_cookie }
    expect(response.cookies[status_cookie]).to eq('ready')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
  end
end
