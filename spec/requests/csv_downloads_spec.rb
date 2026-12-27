# frozen_string_literal: true

require 'rails_helper'
require 'csv'

RSpec.describe 'CSV downloads', type: :request do
  include CensusRegistryFixture
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  it 'sends both Census CSV entry points and an uncleared POST to the human check', :unverified do
    expect(CensusRecordSearch).not_to receive(:generate)
    search_path = census_search_path(year: 1910, format: :csv)

    [census_records_path(year: 1910, format: :csv), search_path].each do |path|
      get path

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(human_check_path(return_to: search_path))
      expect(response.headers['Content-Disposition']).to be_nil
    end

    post search_path

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(human_check_path(return_to: search_path))
    expect(response.headers['Content-Disposition']).to be_nil
  end

  it 'accepts a manual POST after one shared check and reuses it for another CSV' do
    expect(Recaptcha).to have_received(:api_verification_free).once

    get people_path(format: :csv)
    form = response.parsed_body.at_css('form[data-controller="csv-download"]')
    expect(form['method']).to eq('post')
    expect(form.at_css('button[type="submit"]').text.strip).to eq('Download CSV')
    expect(response.headers['Content-Disposition']).to be_nil

    post form['action']

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/csv')
    expect(response.headers['Content-Disposition']).to include('historyforge-people.csv')

    download_csv buildings_path(format: :csv)
    expect(response.headers['Content-Disposition']).to include('historyforge-buildings.csv')
    expect(Recaptcha).to have_received(:api_verification_free).once
  end

  it 'negotiates Census CSV without taking HTML or unsupported formats from the list' do
    [census_records_path(year: 1910), census_search_path(year: 1910)].each do |path|
      get path, headers: { 'Accept' => 'text/csv, text/html' }
      form = response.parsed_body.at_css('form[data-controller="csv-download"]')
      expect(form['action']).to eq(census_search_path(year: 1910, format: :csv))

      get path, headers: { 'Accept' => 'text/html, text/csv' }
      expect(response.parsed_body.at_css('#grid')).to be_present

      get path, headers: { 'Accept' => 'application/json' }
      expect(response).to have_http_status(:not_acceptable)
    end
  end

  it 'checks Census schedule access before a challenge or verified export' do
    set_census_publication(1910, public: false)
    expect(CensusRecordSearch).not_to receive(:generate)

    get census_records_path(year: 1910, format: :csv)
    expect(response).to redirect_to(root_path)
    path = census_search_path(year: 1910, format: :csv)
    get path
    expect(response).to redirect_to(root_path)
    post path
    expect(response).to redirect_to(root_path)
  end

  it 'uses the canonical schedule model and post path for the same year in a different jurisdiction' do
    register_state_census
    federal = create(:census1910_record, last_name: 'Federal', reviewed_at: Time.current)
    row = create(:census1940_record, id: federal.id, last_name: 'State', reviewed_at: Time.current)
    scope = { jurisdiction: 'us-ny', year: 1910, format: :csv }
    get census_records_path(**scope)
    expect(response.parsed_body.at_css('form[data-controller="csv-download"]')['action'])
      .to eq(census_search_path(**scope))

    download_csv census_search_path(**scope), f: ['name']
    expect(CSV.parse(response.body).last).to eq([CensusRecords::DisplayFields.new(row).name, row.id.to_s])
  end

  it 'builds the filtered Census search for a verified CSV export' do
    path = census_search_path(year: 1910, format: :csv)
    allow(CensusRecordSearch).to receive(:generate).and_call_original

    download_csv path, s: { enum_dist_eq: '171' }

    expect(response.media_type).to eq('text/csv')
    expect(response.headers['Content-Disposition']).to include('historyforge-census-records-1910.csv')
    expect(CensusRecordSearch).to have_received(:generate).with(
      hash_including(definition: CensusRegistry.for_jurisdiction('us', 1910), params: hash_including(s: hash_including(enum_dist_eq: '171')))
    ).once
  end

  it 'uses the same census display values in the grid and a verified export' do
    record = create(:census1900_record, reviewed_at: Time.current, first_name: 'Mabel', middle_name: nil,
                    last_name: 'Harris', age: 2, age_months: 3, sex: 'F', attended_school: 1)
    fields = %w[name age sex attended_school]

    get grid_census_records_path(year: 1900, format: :json), params: { f: fields, from: 0, to: 10 }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row.fetch('name')).to include('name' => 'Harris, Mabel', 'id' => record.id)
    expect(row).to include('age' => '2y 3mo', 'sex' => 'Female', 'attended_school' => '1 month')

    download_csv census_search_path(year: 1900, format: :csv), f: fields
    expect(CSV.parse(response.body)).to eq([
      [*fields, 'id'].map { |field| Translator.label(record.class, field) },
      ['Harris, Mabel', '2y 3mo', 'Female', '1 month', record.id.to_s]
    ])
  end

  it 'sends bookmarked legacy CSV links to the current download form' do
    search = 's%5Benum_dist_eq%5D=171'
    {
      "/census/search/1910.csv?#{search}" => "/census/us/1910/search.csv?#{search}",
      '/census/summary/1910.csv?facet=race' => '/census/us/1910/summary.csv?facet=race'
    }.each do |legacy, current|
      get legacy
      follow_redirect! if response.redirect?
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
      form = Nokogiri::HTML(response.body).at_css('form[data-controller="csv-download"]')
      expect(form['action']).to eq(current)
      expect(form['method']).to eq('post')
    end
  end

  it 'requires a POST for each public and administrative download for administrators', :unverified do
    administrator = create(:administrator)
    sign_in administrator
    vocabulary = Vocabulary.create!(name: 'Test terms', machine_name: 'test_terms')
    vocabulary.terms.create!(name: 'Mill worker')

    census_list = census_search_path(year: 1910, format: :csv)
    census_summary = census_summary_path(year: 1910, format: :csv, facet: 'race')
    coverage_template = census_coverage_template_localities_path
    paths = {
      people_path(format: :csv) => download_people_csv_path,
      buildings_path(format: :csv) => download_buildings_csv_path,
      census_list => census_list,
      census_summary => census_summary,
      vocabulary_terms_path(vocabulary, format: :csv) => download_terms_csv_path(vocabulary),
      coverage_template => coverage_template,
    }
    paths.each do |path, post_path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/html')
      expect(response.headers['Content-Disposition']).to be_nil
      expect(response.headers['Cache-Control']).to eq('no-store')
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')

      form = Nokogiri::HTML(response.body).at_css('form[data-controller="csv-download"]')
      expect(form['action']).to eq(post_path)
      expect(form['method']).to eq('post')

      post post_path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/csv')
      expect(response.headers['Content-Disposition']).to include('attachment;')
    end
    expect(Recaptcha).not_to have_received(:api_verification_free)

    get vocabulary_terms_path(vocabulary)
    expect(response).to have_http_status(:ok)
    csv_link = response.parsed_body.at_css("a[href='#{vocabulary_terms_path(vocabulary, format: :csv)}']")
    expect(csv_link).to be_present
    expect(csv_link['rel']).to be_nil

    download_csv vocabulary_terms_path(vocabulary, format: :csv)
    expect(response.media_type).to eq('text/csv')
    expect(CSV.parse(response.body)).to eq([['Mill worker']])

    sign_out administrator
    get vocabulary_terms_path(vocabulary, format: :csv)
    expect(response).to redirect_to(root_path)

    get people_path
    expect(response.parsed_body.at_css('a[data-grid-csv]')['rel']).to eq('nofollow')
  end

  it 'exports only supported grid columns in selection order' do
    person = create(:person, first_name: 'Mabel', last_name: 'Harris', birth_year: 1880)

    download_csv people_path(format: :csv), f: %w[birth_year unlisted_column notes name]

    expect(response.media_type).to eq('text/csv')
    rows = CSV.parse(response.body)
    expect(rows.first).to eq(%w[birth_year name id].map { |field| Translator.label(Person, field) })
    expect(rows.last).to eq(['1880', 'Harris, Mabel', person.id.to_s])
  end

  it 'uses the same building display values in the grid and a verified export' do
    building = create(:building, :reviewed, year_earliest: 1890, year_earliest_circa: true)
    fields = %w[year_earliest street_address building_type stories]

    get grid_buildings_path(format: :json), params: { f: fields, from: 0, to: 10 }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row).to include('year_earliest' => '1890 (ca.)', 'building_type' => 'Public', 'stories' => 1)
    expect(row.fetch('street_address')).to include('name' => building.primary_street_address, 'id' => building.id)

    download_csv buildings_path(format: :csv), f: fields

    expect(response.media_type).to eq('text/csv')
    expect(CSV.parse(response.body)).to eq([
      [*fields, 'id'].map { |field| Translator.label(Building, field) },
      ['1890 (ca.)', building.primary_street_address, 'Public', '1', building.id.to_s]
    ])
  end

  it 'checks Building read access before starting or generating an export' do
    ability = Ability.new(nil)
    ability.cannot :read, Building
    allow_any_instance_of(Buildings::ExportsController).to receive(:current_ability).and_return(ability)
    expect(Buildings::SearchCriteria).not_to receive(:new)

    get buildings_path(format: :csv)
    expect(response).to redirect_to(root_path)
    post download_buildings_csv_path
    expect(response).to redirect_to(root_path)
  end

  it 'carries Building criteria through the human check and the manual download form', :unverified do
    expect(Buildings::SearchCriteria).not_to receive(:new)
    criteria = { near: '42.44+-76.49', f: %w[year_earliest street_address] }
    retry_path = buildings_path(format: :csv, **criteria)

    post download_buildings_csv_path(**criteria)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(human_check_path(return_to: retry_path))
    expect(response.headers['Content-Disposition']).to be_nil
    follow_redirect!
    expect(response).to have_http_status(:ok)
    post human_check_path, params: { return_to: retry_path, human_check_token: human_token }
    expect(response).to redirect_to(retry_path)
    follow_redirect!

    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    form = response.parsed_body.at_css('form[data-controller="csv-download"]')
    expect(form['action']).to eq(download_buildings_csv_path(**criteria))
    expect(form.at_css('a[rel="nofollow"]')['href']).to eq(retry_path)
  end

  it 'keeps HTML and unsupported Buildings formats separate from negotiated CSV' do
    get buildings_path, headers: { 'Accept' => 'text/csv, text/html' }
    expect(response.parsed_body.at_css('form[data-controller="csv-download"]')).to be_present

    get buildings_path, params: { format: :csv }
    expect(response.parsed_body.at_css('form[data-controller="csv-download"]')).to be_present

    ['*/*', 'text/html, text/csv', 'application/json, text/html'].each do |accept|
      get buildings_path, headers: { 'Accept' => accept }
      expect(response.parsed_body.at_css('#grid')).to be_present
    end

    get buildings_path(format: :html), headers: { 'Accept' => 'text/csv' }
    expect(response.parsed_body.at_css('#grid')).to be_present

    expect(Buildings::SearchCriteria).not_to receive(:new)
    get buildings_path(format: :json), headers: { 'Accept' => 'text/csv' }
    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'checks People read access before starting or generating an export' do
    ability = Ability.new(nil)
    ability.cannot :read, Person
    allow_any_instance_of(People::ExportsController).to receive(:current_ability).and_return(ability)
    expect(PersonSearch).not_to receive(:generate)

    get people_path(format: :csv)
    expect(response).to redirect_to(root_path)
    post download_people_csv_path
    expect(response).to redirect_to(root_path)
  end

  it 'keeps HTML and unsupported People formats separate from negotiated CSV' do
    get people_path, headers: { 'Accept' => 'text/csv, text/html' }
    expect(response.parsed_body.at_css('form[data-controller="csv-download"]')).to be_present

    get people_path, params: { format: :csv }
    expect(response.parsed_body.at_css('form[data-controller="csv-download"]')).to be_present

    [{}, { 'Accept' => '*/*' }, { 'Accept' => 'text/html, text/csv' }].each do |headers|
      get(people_path, headers:)
      expect(response.parsed_body.at_css('#grid')).to be_present
    end

    get people_path(format: :html), headers: { 'Accept' => 'text/csv' }
    expect(response.parsed_body.at_css('#grid')).to be_present
    get people_path(format: :json), headers: { 'Accept' => 'text/csv' }
    expect(response).to have_http_status(:not_acceptable)
  end

  it 'preserves negotiated People CSV and its filters when starting the human check', :unverified do
    criteria = { s: { names_last_name_eq: 'Smith' }, f: %w[name birth_year] }
    get people_path(**criteria), headers: { 'Accept' => 'text/plain, text/csv;q=0.9' }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to(human_check_path(return_to: people_path(format: :csv, **criteria)))
    expect(response.headers['Content-Disposition']).to be_nil
    expect(Recaptcha).not_to have_received(:api_verification_free)
  end
end
