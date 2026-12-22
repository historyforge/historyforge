# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Jurisdiction-aware Census URLs', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:record) do
    create(:census1910_record, first_name: 'Daisy', last_name: 'Drake', middle_name: nil, reviewed_at: Time.current)
  end

  it 'generates canonical census paths from all federal definitions and keeps polymorphic paths working' do
    CensusRegistry.all.each do |definition|
      year = definition.year
      record = definition.model.new(id: 123)
      scope = "/census/us/#{year}"

      expect(census_records_path(year:)).to eq(scope)
      expect(census_search_path(year:)).to eq("#{scope}/search")
      expect(census_summary_path(year:)).to eq("#{scope}/summary")
      expect(polymorphic_path(record)).to eq(scope)
      allow(record).to receive(:persisted?).and_return(true)
      expect(polymorphic_path(record)).to eq("#{scope}/123")
      expect(Rails.application.routes.recognize_path("#{scope}/123")).to include(jurisdiction: 'us', year: year.to_s)
    end
  end

  it 'keeps schedules with the same year and row ID distinct' do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    state = CensusRegistry.for_jurisdiction('us', 1940).with(
      id: 'us_ny_test_1910', jurisdiction: 'us-ny', year: 1910, year_in_words: nil
    )
    registry = CensusRegistry.new([federal, state])
    allow(CensusRegistry).to receive(:for_jurisdiction) do |jurisdiction, year|
      registry.for_jurisdiction(jurisdiction, year)
    end
    same_id = record.id
    state_record = create(:census1940_record, id: same_id, reviewed_at: Time.current)
    state_path = census_record_path(jurisdiction: state.jurisdiction, year: state.year, id: same_id)
    federal_path = polymorphic_path(record)

    expect(state_path).to eq("/census/us-ny/1910/#{same_id}")
    expect(federal_path).to eq("/census/us/1910/#{same_id}")

    get "#{state_path}.json"
    expect(response.parsed_body).to include('name' => CensusRecords::DisplayFields.new(state_record).name)

    get "#{federal_path}.json"
    expect(response.parsed_body).to include('name' => CensusRecords::DisplayFields.new(record).name)

    get "/census/1910/#{same_id}"
    expect(response).to redirect_to(federal_path)
  end

  it 'keeps the numeric canonical URL when a transcribed name changes' do
    canonical_path = polymorphic_path(record)
    record.update!(last_name: 'Zielińska')

    get canonical_path

    expect(response).to have_http_status(:ok)
    canonical = Nokogiri::HTML(response.body).at_css('link[rel="canonical"]')['href']
    canonical_options = { host: 'www.example.com', protocol: 'http' }.merge(People::PublicUrlOptions.call)
    expect(canonical).to eq(census_record_url(jurisdiction: 'us', year: 1910, id: record.id, **canonical_options))
  end

  it 'applies read authorization at the canonical destination of a legacy redirect' do
    record.update!(reviewed_at: nil)
    canonical = polymorphic_path(record)
    get canonical
    expect(response).to redirect_to(root_path)

    get "/census/1910/#{record.id}"
    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to(canonical)
    follow_redirect!
    expect(response).to redirect_to(root_path)

    get "/census/1910/#{record.id}.json"
    expect(response).to redirect_to(root_path)

    sign_in create(:administrator)
    get "/census/1910/#{record.id}"
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it 'rejects unknown jurisdiction/year pairs and missing records' do
    ["/census/us-ny/1910/#{record.id}", "/census/us/1890/#{record.id}", "/census/us/1910/#{record.id + 1_000_000}"].each do |path|
      expect { get path }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  it 'rejects nonnumeric Census record IDs on legacy and canonical routes' do
    ["/census/1910/#{record.id}-extra", "/census/us/1910/#{record.id}extra",
     "/census/us/1910/0#{record.id}"].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'continues to serve the legacy JSON detail URL and accept a legacy transcription update' do
    record_path = "/census/1910/#{record.id}"
    get "#{record_path}.json"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => CensusRecords::DisplayFields.new(record).name, 'id' => record.id)

    get record_path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => CensusRecords::DisplayFields.new(record).name, 'id' => record.id)

    sign_in create(:administrator)
    patch record_path, params: { census_record: { last_name: 'Updated' } }

    expect(response).to redirect_to(polymorphic_path(record))
    expect(record.reload.last_name).to eq('Updated')
  end

  it 'opens a legacy edit link on the canonical form and redirects a legacy delete to the canonical list' do
    sign_in create(:administrator)
    path = "/census/1910/#{record.id}"
    get "#{path}/edit?ref=transcription"
    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to("/census/us/1910/#{record.id}/edit?ref=transcription")

    expect { delete path, headers: { 'Referer' => path } }.to change(Census1910Record, :count).by(-1)
    expect(response).to redirect_to('/census/us/1910')
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it 'returns to the canonical record after review from an open legacy form' do
    sign_in create(:administrator)
    record.update!(reviewed_at: nil)
    path = "/census/1910/#{record.id}"

    put "#{path}/reviewed", headers: { 'Referer' => path }

    expect(record.reload.reviewed_at).to be_present
    expect(response).to redirect_to(polymorphic_path(record))
  end

  it 'gives Forge a canonical return URL with the old search criteria intact' do
    query = 's%5Blast_name_eq%5D=Van+Dyke&results=1'
    get forge_path, params: { people: 1910, census_return: "/census/1910?#{query}" }

    expect(response).to have_http_status(:ok)
    initial_state = Nokogiri::HTML(response.body).at_css('#forge')['data-initial-state']
    expect(JSON.parse(initial_state).dig('search', 'returnLink', 'href')).to eq("/census/us/1910/search?#{query}")
  end
  it 'offers registered censuses from different jurisdictions and keeps the return link on the selected census' do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    state = federal.with(id: 'us_ny_test_1910', jurisdiction: 'us-ny', name: '1910 New York State Census')
    disabled = state.with(id: 'us_ny_test_1890', year: 1890)
    allow(CensusRegistry).to receive(:all).and_return([federal, state, disabled])

    query = 's%5Blast_name_eq%5D=Van+Dyke&results=1'
    path = "/census/us-ny/1910/search?#{query}"
    get forge_path, params: { census: state.id, people: 1910, census_return: path }

    initial_state = Nokogiri::HTML(response.body).at_css('#forge')['data-initial-state']
    search = JSON.parse(initial_state).fetch('search')
    expect(search.fetch('censuses').pluck('id', 'jurisdiction', 'year')).to eq(
      [[federal.id, 'us', 1910], [state.id, 'us-ny', 1910]],
    )
    expect(search.dig('params', 'census')).to eq(state.id)
    expect(search.dig('returnLink', 'href')).to eq(path)
  end

end
