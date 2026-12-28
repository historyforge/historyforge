# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Shared human check', type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveSupport::Testing::TimeHelpers
  include_context 'Human check provider'

  let(:search) { '/census/us/1910/search?results=1&s%5Blast_name_eq%5D=Van+Dyke&sort%5B0%5D%5Bsort%5D=desc' }
  let(:summary) { census_summary_path(year: 1910, facet: 'race') }
  let(:grid) { grid_census_records_path(year: 1910, format: :json) }

  def pass_check(path)
    post human_check_path, params: { return_to: path, human_check_token: human_token }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(path)
  end

  it 'defers queries until verification and keeps each tab’s original destination' do
    expect(CensusRecordSearch).not_to receive(:generate)
    expect(CensusSummaries::Report).not_to receive(:new)
    [search, summary, census_records_path(year: 1910), census_records_path(year: 1910, s: { age_eq: 12 })].each do |url|
      get url
      expect_human_handoff(url)
    end
    get human_check_path(return_to: search)
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.parsed_body.at_css('input[name="return_to"]')['value']).to eq(search)
    expect(response.parsed_body.at_css('#main-header')).to be_nil
    pass_check(summary)
    get human_check_path(return_to: search)
    expect(response).to redirect_to(search)
    expect(Recaptcha).to have_received(:api_verification_free).once
  end

  it 'uses one fixed day of clearance across lists, grids, summaries and CSVs, isolated by visitor' do
    freeze_time do
      pass_check(search)
      follow_redirect!
      expect(response.parsed_body.at_css('#grid')).to be_present
      other = open_session
      other.get summary
      expect_human_handoff(summary, other.response)
      travel 23.hours
      get summary
      expect(response).to have_http_status(:ok)
      get grid
      expect(response.media_type).to eq('application/json')
      get people_path(format: :csv)
      expect(response.parsed_body.at_css('form[data-controller="csv-download"]')).to be_present
      travel 1.hour
      get summary
      expect_human_handoff(summary)
      get grid
      expect(response).to have_http_status(:forbidden)
      expect(response.headers['X-Human-Check']).to eq('required')
      post download_buildings_csv_path
      expect(response).to redirect_to(human_check_path(return_to: buildings_path(format: :csv)))
    end
  end

  it 'protects direct grid rows, value lookups and refinement counts before querying' do
    expect(CensusRecordSearch).not_to receive(:generate)
    [{}, { refine: 1 }, { query_values: 'occupation', term: 'B' }].each do |params|
      get(grid, params:)
      expect(response).to have_http_status(:forbidden)
      expect(response.headers['X-Human-Check']).to eq('required')
      expect(response.body).to be_empty
    end
  end

  it 'leaves records and other directories public and skips the check for signed-in readers' do
    record = create(:census1910_record, reviewed_at: Time.current)
    [people_path, buildings_path, census_record_path(year: 1910, id: record.id)].each do |url|
      get url
      expect(response).to have_http_status(:ok)
    end
    sign_in create(:active_user)
    [search, summary, grid, people_path(format: :csv)].each do |url|
      get url
      expect(response).to have_http_status(:ok)
    end
    expect(Recaptcha).not_to have_received(:api_verification_free)
  end

  it 'renders the check as HTML when following a negotiated CSV handoff' do
    headers = { 'Accept' => 'text/csv' }
    get census_search_path(year: 1910), headers: headers
    path = expect_human_handoff(census_search_path(year: 1910, format: :csv))
    get path, headers: headers
    expect(response.media_type).to eq('text/html')
    expect(response.parsed_body.at_css('input[name="human_check_token"]')).to be_present
  end

  it 'returns a validated destination to the browser only after a successful check' do
    post human_check_path, params: { return_to: search, human_check_token: human_token }, xhr: true
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq('destination' => search)
    get search
    expect(response.parsed_body.at_css('#grid')).to be_present
    post human_check_path, params: { return_to: summary }, xhr: true
    expect(response.parsed_body).to eq('destination' => summary)
    expect(Recaptcha).to have_received(:api_verification_free).once
  end

  it 'keeps failed browser checks retryable without clearing the session' do
    human_reply['success'] = false
    post human_check_path, params: { return_to: search, human_check_token: human_token }, xhr: true
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.fetch('error')).to include('could not verify')
    get search
    expect_human_handoff(search)
  end

  it 'rejects off-site, malformed and recursive destinations before verification' do
    [nil, ['bad'], '//example.org/', 'https://example.org/', '/\\example.org', '/bad%path', human_check_path].each do |bad|
      get human_check_path, params: { return_to: bad }
      expect(response).to have_http_status(:bad_request)
      post human_check_path, params: { return_to: bad, human_check_token: human_token }
      expect(response).to have_http_status(:bad_request)
      post human_check_path, params: { return_to: bad, human_check_token: human_token }, xhr: true
      expect(response).to have_http_status(:bad_request)
    end
    expect(Recaptcha).not_to have_received(:api_verification_free)
  end

  it 'requires a token in the request body with the expected action, success and score' do
    post human_check_path(human_check_token: human_token), params: { return_to: summary }
    expect(response).to have_http_status(:unprocessable_content)
    post human_check_path, params: { return_to: summary, human_check_token: [human_token] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(Recaptcha).not_to have_received(:api_verification_free)
    [{ 'success' => false }, { 'score' => 0.1 }, { 'action' => 'contact' }].each do |failure|
      human_reply.merge!('success' => true, 'score' => 0.9, 'action' => 'human_check').merge!(failure)
      post human_check_path, params: { return_to: summary, human_check_token: human_token }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.at_css('[role="alert"]').text).to include('could not verify')
      get summary
      expect_human_handoff(summary)
    end
  end

  it 'fails visibly without granting clearance if the configured provider is unreachable' do
    allow(Recaptcha).to receive(:api_verification_free).and_raise(Recaptcha::RecaptchaError, 'unreachable')
    post human_check_path, params: { return_to: summary, human_check_token: human_token }
    expect(response).to have_http_status(:service_unavailable)
    expect(response.body).to include('temporarily unavailable')
    post human_check_path, params: { return_to: summary, human_check_token: human_token }, xhr: true
    expect(response).to have_http_status(:service_unavailable)
    expect(response.parsed_body.fetch('error')).to include('temporarily unavailable')
    get search
    expect_human_handoff(search)
  end

  [[nil, nil], [' ', 'secret'], ['site', nil]].each do |site_key, secret_key|
    it "skips verification with site key #{site_key.inspect} and secret #{secret_key.inspect} without issuing a pass" do
      allow(AppConfig).to receive(:[]).with(:recaptcha_site_key).and_return(site_key)
      allow(AppConfig).to receive(:[]).with(:recaptcha_secret_key).and_return(secret_key)

      get search
      expect(response.parsed_body.at_css('#grid')).to be_present
      get grid
      expect(response.media_type).to eq('application/json')
      get summary
      expect(response).to have_http_status(:ok)
      get people_path(format: :csv)
      form = response.parsed_body.at_css('form[data-controller="csv-download"]')
      post form['action']
      expect(response.headers['Content-Disposition']).to include('historyforge-people.csv')

      get human_check_path(return_to: summary)
      expect(response).to redirect_to(summary)
      post human_check_path, params: { return_to: search, human_check_token: human_token }
      expect(response).to redirect_to(search)
      expect(Recaptcha).not_to have_received(:api_verification_free)

      allow(AppConfig).to receive(:[]).with(:recaptcha_site_key).and_return('test-site-key')
      allow(AppConfig).to receive(:[]).with(:recaptcha_secret_key).and_return('test-secret-key')
      get summary
      expect_human_handoff(summary)
    end
  end
end
