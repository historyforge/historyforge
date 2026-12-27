# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census crawl routes', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  let(:query) { 's%5Blast_name_cont%5D=Van+Dyke&facet=race&facet=sex&ref=https%3a%2f%2fexample.test%2fsearch%20results' }

  it 'permanently redirects the legacy year URL without rewriting the query string' do
    expect(census_search_path(year: 1910)).to eq('/census/us/1910/search')

    get "/census/1910?#{query}"

    expect(response).to have_http_status(:moved_permanently)
    expect(response.location).to eq("http://www.example.com/census/us/1910?#{query}")

    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
  end

  it 'permanently redirects legacy CSV to the canonical year challenge with its query string' do
    sign_in create(:active_user)
    get "/census/1910.csv?#{query}"

    expect(response).to have_http_status(:moved_permanently)
    expect(response.location).to eq("http://www.example.com/census/us/1910.csv?#{query}")
    follow_redirect!
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
  end

  it 'permanently redirects both legacy HTML summary paths with their query string' do
    expect(census_summary_path(year: 1910)).to eq('/census/us/1910/summary')

    %w[/census/1910/summary /census/summary/1910].each do |legacy_path|
      get "#{legacy_path}?#{query}"

      expect(response).to have_http_status(:moved_permanently)
      expect(response.location).to eq("http://www.example.com/census/us/1910/summary?#{query}")
    end
  end

  it 'redirects a legacy HEAD request before looking up the record' do
    expect(Census1910Record).not_to receive(:find)

    head "/census/1910/123?#{query}"

    expect(response).to have_http_status(:moved_permanently)
    expect(response.location).to eq("http://www.example.com/census/us/1910/123?#{query}")
    expect(response.body).to be_empty
  end

  it 'redirects an unfiltered landing page to the canonical landing page' do
    get '/census/1910'

    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to('/census/us/1910')
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
  end

  it 'accepts the explicit results flag and census route year without unpermitted parameter warnings' do
    warnings = []
    allow(ActionController::Parameters).to receive(:action_on_unpermitted_parameters).and_return(:log)
    capture = ->(event) { warnings.concat(event.payload[:keys]) }

    ActiveSupport::Notifications.subscribed(capture, 'unpermitted_parameters.action_controller') do
      get '/census/us/1910/search', params: { results: '1' }
    end

    expect(response).to have_http_status(:ok)
    expect(warnings).to be_empty
  end

  it 'serves both filtered HTML URLs with identical grid criteria and noindex' do
    criteria = { results: '1', s: { last_name_eq: 'Smith' }, sort: { '0' => { colId: 'id', sort: 'desc' } } }
    paths = [census_records_path(year: 1910), census_search_path(year: 1910)]
    urls = paths.map do |path|
      get path, params: criteria
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Robots-Tag']).to eq('noindex')
      response.parsed_body.at_css('#grid')['data-results-url']
    end
    expect(urls.uniq.size).to eq(1)

    get census_records_path(year: 1910), params: { reset: '1' }
    follow_redirect!
    expect(response.headers['X-Robots-Tag']).to be_nil
  end

  it 'indexes an unfiltered year but marks sorted, scoped, summary and locality lists noindex' do
    locality = create(:locality)
    path = census_records_path(year: 1910)
    get path
    expect(response.headers['X-Robots-Tag']).to be_nil

    [
      { sort: { '0' => { colId: 'name', sort: 'asc' } } },
      { scope: 'unhoused' },
      { summary_rows: { sex: 'value:Male' } },
      { locality_slug: locality.slug },
    ].each do |criteria|
      get path, params: criteria.merge(results: '1')
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Robots-Tag']).to eq('noindex')
    end
  end

  it 'rejects invalid search filters on HTML and CSV landing pages' do
    sign_in create(:active_user)
    [census_records_path(year: 1910), census_records_path(year: 1910, format: :csv)].each do |path|
      get path, params: { s: '["invalid"]' }
      expect(response).to have_http_status(:bad_request)
    end
  end

  it 'returns 406 on former collection JSON URLs' do
    ['/census/1910.json', '/census/us/1910.json', '/census/us/1910/search.json'].each do |path|
      get path, params: { s: { last_name_cont: 'Brown' } }

      expect(response).to have_http_status(:not_acceptable)
      expect(response.body).to be_empty
    end
  end

  it 'serves individual records with and without query parameters' do
    record = create(:census1910_record, reviewed_at: Time.current)
    ["", "?ref=%2fsummary&s%5Blast_name_cont%5D=Brown"].each do |suffix|
      get "/census/1910/#{record.id}#{suffix}"

      expect(response).to have_http_status(:moved_permanently)
      expect(response.location).to eq("http://www.example.com/census/us/1910/#{record.id}#{suffix}")
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/html')
      expect(response.headers['X-Robots-Tag']).to be_nil
    end
  end
end
