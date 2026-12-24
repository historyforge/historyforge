# frozen_string_literal: true

require 'rails_helper'
require 'csv'

RSpec.describe 'Census grid', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  def query(url)
    Rack::Utils.parse_nested_query(URI.parse(url).query)
  end

  def grid_rows(url, **range)
    get url, params: range
    expect(response).to have_http_status(:ok)
    response.parsed_body.pluck('name')
  end

  it 'applies detail row permissions to rows, refinements, value suggestions, and CSV' do
    viewer = create(:active_user)
    reviewed = create(:census1910_record, occupation: 'Bookbinder', reviewed_at: Time.current)
    own = create(:census1910_record, occupation: 'Bookkeeper', created_by: viewer)
    hidden = create(:census1910_record, occupation: 'Bookseller', created_by: create(:census_taker))
    sign_in viewer

    get census_record_path(year: 1910, id: hidden.id)
    expect(response).to redirect_to(root_path)
    path = grid_census_records_path(year: 1910, format: :json)
    expect(grid_rows(path).pluck('id')).to contain_exactly(reviewed.id, own.id)

    get path, params: { query_values: 'occupation', term: 'Book' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to contain_exactly('Bookbinder', 'Bookkeeper')

    get path, params: { refine: '1' }
    expect(response).to have_http_status(:ok)
    occupations = response.parsed_body.find { |field| field.fetch('field') == 'occupation' }
    expect(occupations.fetch('values')).to contain_exactly(['Bookbinder', 1], ['Bookkeeper', 1])

    download_csv census_search_path(year: 1910, format: :csv), f: ['occupation']
    expect(CSV.parse(response.body).drop(1)).to contain_exactly(
      ['Bookbinder', reviewed.id.to_s], ['Bookkeeper', own.id.to_s]
    )

    sign_in create(:census_taker)
    expect(grid_rows(path).pluck('id')).to contain_exactly(reviewed.id, own.id, hidden.id)
  end

  it 'bounds rows from the rendered URL while Next and CSV use the full ordered list' do
    locality = create(:locality)
    records = 103.times.map do |index|
      create(:census1910_record, locality:, last_name: 'Bishop', page_number: index / 50 + 1,
                                line_number: index % 50 + 1, reviewed_at: Time.current)
    end
    create(:census1910_record, locality:, last_name: 'Other', page_number: 4, reviewed_at: Time.current)
    post columns_census_records_path(year: 1910), params: { f: %w[name occupation] }
    expect(response).to have_http_status(:see_other)
    criteria = { s: { last_name_eq: 'Bishop' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    get census_search_path(year: 1910, locality_slug: locality.slug, **criteria)
    expect(response).to have_http_status(:ok)
    document = response.parsed_body
    url = document.at_css('#grid')['data-results-url']
    expect(URI.parse(url).path).to eq(grid_census_records_path(year: 1910, format: :json))
    saved = session[:searches].deep_dup

    first = grid_rows(url)
    second = grid_rows(url, from: 100)
    expect(first.size).to eq(100)
    expect(second.size).to eq(3)
    expect(grid_rows(url, to: 500)).to eq(first)
    expect(grid_rows(url, from: 100, to: 99)).to be_empty
    expect((first + second).pluck('id')).to eq(records.map(&:id))
    expect(session[:searches]).to eq(saved)

    navigation = query(first.last.fetch('href')).fetch('navigation')
    get next_census_record_path(year: 1910, id: records[99].id, navigation:)
    expect(response).to redirect_to(second.first.fetch('href'))

    download_csv document.at_css('[data-grid-csv]')['href'], from: 100, to: 101
    expect(CSV.parse(response.body).drop(1).map { |row| row.last.to_i }).to eq(records.map(&:id))
  end

  it 'uses the HTML grid URL for summary-filtered refinements and recorded values' do
    locality = create(:locality)
    create(:census1910_record, locality:, last_name: 'Smith', race: 'B', occupation: 'Carpenter', reviewed_at: Time.current)
    create(:census1910_record, locality:, last_name: 'Smith', race: 'W', occupation: 'Carpet weaver', reviewed_at: Time.current)
    get census_search_path(year: 1910, locality_slug: locality.slug, summary_rows: { race: 'value:Black' },
                           s: { last_name_eq: 'Smith' })
    url = response.parsed_body.at_css('#grid')['data-results-url']

    get url, params: { query_values: 'occupation', term: 'Carp' }
    expect(response.parsed_body).to eq(['Carpenter'])
    get url, params: { refine: '1' }
    expect(response.parsed_body.to_json).to include('Carpenter')
    expect(response.parsed_body.to_json).not_to include('Carpet weaver')
  end

  it 'checks schedule visibility before building a search for rows, values or columns' do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(false)
    expect(CensusRecordSearch).not_to receive(:generate)

    get grid_census_records_path(year: 1910, format: :json)
    expect(response).to redirect_to(root_path)
    get grid_census_records_path(year: 1910, format: :json, query_values: 'occupation')
    expect(response).to redirect_to(root_path)
    post columns_census_records_path(year: 1910), params: { f: ['name'] }
    expect(response).to redirect_to(root_path)
  end

  it 'keeps row URLs, models and preferences distinct for two jurisdictions with the same year' do
    state = CensusRegistry.for_jurisdiction('us', 1940).with(
      id: 'us_ny_test_1910', jurisdiction: 'us-ny', year: 1910, year_in_words: nil
    )
    allow(CensusRegistry).to receive(:for_jurisdiction).and_call_original
    allow(CensusRegistry).to receive(:for_jurisdiction).with('us-ny', '1910').and_return(state)
    allow(CensusRegistry).to receive(:for_model).and_call_original
    allow(CensusRegistry).to receive(:for_model).with(Census1940Record).and_return(state)
    federal_row = create(:census1910_record, last_name: 'Federal', reviewed_at: Time.current)
    state_row = create(:census1940_record, id: federal_row.id, last_name: 'State', reviewed_at: Time.current)

    [['us', federal_row, %w[name occupation]], ['us-ny', state_row, %w[name age]]].each do |jurisdiction, row, fields|
      post columns_census_records_path(jurisdiction:, year: 1910), params: { f: fields }
      expect(response).to redirect_to(census_search_path(jurisdiction:, year: 1910, results: '1'))
      follow_redirect!
      url = response.parsed_body.at_css('#grid')['data-results-url']
      expect(query(url).fetch('f')).to eq(fields)
      match = grid_rows(url).sole
      expect(match.fetch('name')).to eq(CensusRecords::DisplayFields.new(row).name)
      expect(URI.parse(match.fetch('href')).path).to eq(census_record_path(jurisdiction:, year: 1910, id: row.id))
    end

    [['us', federal_row, %w[name occupation]], ['us-ny', state_row, %w[name age]]].each do |jurisdiction, row, fields|
      schedule = { jurisdiction:, year: 1910 }
      criteria = { s: { last_name_eq: row.last_name } }
      get census_search_path(**schedule, **criteria)
      expect(query(response.parsed_body.at_css('#grid')['data-results-url']).fetch('f')).to eq(fields + ['last_name'])
    end

    [['us', federal_row], ['us-ny', state_row]].each do |jurisdiction, row|
      schedule = { jurisdiction:, year: 1910 }
      criteria = { s: { last_name_eq: row.last_name } }
      get next_census_record_path(**schedule, id: row.id)
      expect(response).to redirect_to(census_record_path(**schedule, id: row.id, navigation: criteria.merge(results: '1')))

      get return_to_search_census_record_path(**schedule, id: row.id)
      expect(response).to redirect_to(census_records_path(**schedule))
      follow_redirect!
      expect(response).to redirect_to(census_search_path(**schedule, **criteria))
    end
  end
end
