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
      expect(CensusRecordUrl.path(record)).to eq("#{scope}/123")
      expect(census_search_path(year:)).to eq("#{scope}/search")
      expect(census_summary_path(year:)).to eq("#{scope}/summary")
      expect(polymorphic_path(record)).to eq(scope)
      expect(Rails.application.routes.recognize_path("#{scope}/123")).to include(jurisdiction: 'us', year: year.to_s)
    end
  end

  it 'keeps schedules with the same year and row ID distinct' do
    federal = CensusRegistry.legacy_federal(1910)
    state = CensusRegistry.legacy_federal(1940).with(
      id: 'us_ny_test_1910', jurisdiction: 'us-ny', year: 1910, year_in_words: nil
    )
    registry = CensusRegistry.new([federal, state])
    allow(CensusRegistry).to receive(:for_jurisdiction) do |jurisdiction, year|
      registry.for_jurisdiction(jurisdiction, year)
    end
    same_id = record.id
    state_record = create(:census1940_record, id: same_id, reviewed_at: Time.current)
    state_reference = Struct.new(:census_definition, :id).new(state, same_id)
    state_path = CensusRecordUrl.path(state_reference)
    federal_path = CensusRecordUrl.path(record)

    expect(state_path).to eq("/census/us-ny/1910/#{same_id}")
    expect(federal_path).to eq("/census/us/1910/#{same_id}")

    get "#{state_path}.json"
    expect(response.parsed_body).to include('name' => state_record.decorate.name)

    get "#{federal_path}.json"
    expect(response.parsed_body).to include('name' => record.decorate.name)

    get "/census/1910/#{same_id}"
    expect(response).to redirect_to(federal_path)
  end

  it 'keeps the canonical identity when a transcribed name and its descriptive URL change' do
    person = create(:person, first_name: 'Different', last_name: 'Name')
    record.update!(person:)
    canonical_path = CensusRecordUrl.path(record)
    outdated = CensusRecordUrl.path(record.decorate, descriptive: true)
    expect(outdated).to eq("#{canonical_path}-drake-daisy")
    record.update!(last_name: 'Zielińska')
    current = CensusRecordUrl.path(record.decorate, descriptive: true)
    expect(URI::DEFAULT_PARSER.unescape(current)).to eq("#{canonical_path}-zielińska-daisy")

    [canonical_path, outdated, current].each do |path|
      get path

      expect(response).to have_http_status(:ok)
      canonical = Nokogiri::HTML(response.body).at_css('link[rel="canonical"]')['href']
      canonical_options = { host: 'www.example.com', protocol: 'http' }.merge(People::PublicUrlOptions.call)
      expect(canonical).to eq(CensusRecordUrl.canonical(record, **canonical_options))
    end
  end

  it 'does not redirect an unreadable legacy record or expose it at a descriptive URL' do
    record.update!(reviewed_at: nil)
    canonical = CensusRecordUrl.path(record)
    [canonical, "#{canonical}-old-name", "/census/1910/#{record.id}"].each do |path|
      get path
      expect(response).to redirect_to(root_path)
    end

    sign_in create(:administrator)
    get "/census/1910/#{record.id}"
    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to(canonical)
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it 'rejects unknown jurisdiction/year pairs and malformed or missing record IDs' do
    ["/census/us-ny/1910/#{record.id}", "/census/us/1890/#{record.id}", "/census/us/1910/#{record.id}foo",
     "/census/us/1910/0#{record.id}-old-name", "/census/us/1910/#{record.id + 1_000_000}"].each do |path|
      expect { get path }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  it 'continues to serve the legacy JSON detail URL and accept a legacy transcription update' do
    record_path = "/census/1910/#{record.id}"
    get "#{record_path}.json"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => record.decorate.name, 'id' => record.id)

    sign_in create(:administrator)
    patch record_path, params: { census_record: { last_name: 'Updated' } }

    expect(response).to redirect_to(CensusRecordUrl.path(record))
    expect(record.reload.last_name).to eq('Updated')
  end
end
