# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census summaries', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'
  include CensusPublicationSettings

  before do
    CensusYears.each { |year| set_census_publication(year, public: year == 1910, private: false) }
  end

  before do |example|
    sign_in create(:active_user) unless example.metadata[:signed_out]
  end

  it 'requires login for public schedule summaries and omits guest destinations', :signed_out do
    path = census_summary_path(year: 1910, facet: 'race')
    get census_search_path(year: 1910, results: '1')
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('#search-map')).to be_present
    expect(response.parsed_body.at_css('a[href*="/summary"]')).to be_nil

    get forge_path, params: { people: 1910, census_return: path }
    search = JSON.parse(response.parsed_body.at_css('#forge')['data-initial-state']).fetch('search')
    expect(search.fetch('censuses').sole.fetch('summary')).to be_nil
    expect(search.fetch('returnLink')).to be_nil

    get path
    expect(response).to redirect_to(new_user_session_path)
    reader = create(:active_user)
    post user_session_path, params: { user: { email: reader.email, password: 'b1g_sekrit' } }
    expect(response).to redirect_to(path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('select[name="facet"] option[selected]')['value']).to eq('race')
  end

  it 'compares sex within each race and drills into the same pair of values through List and Map' do
    locality = create(:locality)
    locality.census_coverages.create!(census_year: 1910, expected_records: 10,
                                      target_basis: 'Published population', source: 'Census Table 1')
    attributes = { locality:, page_number: 3, reviewed_at: Time.current }
    included = create(:building, :reviewed, locality:)
    excluded = create(:building, :reviewed, locality:)
    create(:census1910_record, **attributes, sex: 'F', race: 'B', building: included)
    create(:census1910_record, **attributes, sex: 'F', race: 'W')
    create(:census1910_record, **attributes, sex: 'M', race: 'B', building: excluded)
    create(:census1910_record, **attributes, sex: nil, race: 'B')
    create(:census1910_record, **attributes, sex: 'F', race: nil)
    create(:census1910_record, **attributes.merge(page_number: 4), sex: 'F', race: 'B')
    query = { year: 1910, facet: 'race', split_by: 'sex', chart_mode: 'stacked', summary_locality: locality.id, s: { page_number_eq: '3' } }

    get census_summary_path(query)
    expect(response).to have_http_status(:ok)
    expect(response.headers['X-Robots-Tag']).to eq('noindex')
    document = Nokogiri::HTML(response.body)
    expect(document.text).to include('6 transcribed / 10 expected', '6 reviewed')
    expect(document.css('thead th').map { |cell| cell.text.strip }).to eq(['Race↑', 'Male', 'Female', 'Total↕'])
    expect(document.css('tbody tr').map { |row| row.css('th, td').map(&:text) }).to eq([
      ['White', '0 (0%)', '1 (100%)', '1'], ['Black', '1 (50%)', '1 (50%)', '2']
    ])
    expect(document.at_css('tbody a[aria-label="View records for White in Male"]')).to be_nil
    expect(document.at_css('select[name="split_by"] option[selected]').text).to eq('Sex')
    row_path = document.at_css('a[aria-label="View records for Black in Female"]')['href']
    get row_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('1 matching record', 'Race: Black', 'Sex: Female')
    list = Nokogiri::HTML(response.body)
    expect(list.at_css('a[data-grid-csv]')['rel']).to eq('nofollow')
    form = list.at_css('form#new_s')
    expect(list.at_css('#search-map[form="new_s"]')).to be_present
    expect(form.at_css('input[name="split_by"]')['value']).to eq('sex')
    expect(form.at_css('input[name="chart_mode"]')['value']).to eq('stacked')
    expect(form.at_css('input[name="summary_rows[race]"]')['value']).to eq('value:Black')
    expect(form.at_css('input[name="summary_rows[sex]"]')['value']).to eq('value:Female')

    filters = Rack::Utils.parse_nested_query(URI.parse(row_path).query)
    map_criteria = { people: 1910, peopleParams: filters.fetch('s'), summary_rows: filters.fetch('summary_rows') }
    get buildings_path, params: map_criteria
    expect(response).to have_http_status(:ok)
    building_list = response.parsed_body
    get building_list.at_css('#grid')['data-results-url']
    expect(response).to have_http_status(:ok)
    address = response.parsed_body.sole.fetch('street_address')
    expect(address.fetch('id')).to eq(included.id)
    href_query = Rack::Utils.parse_nested_query(URI.parse(address.fetch('href')).query)
    expect(href_query.fetch('navigation').fetch('summary_rows')).to eq(filters.fetch('summary_rows'))

    download_csv building_list.at_css('[data-grid-csv]')['href']
    expect(response).to have_http_status(:ok)
    expect(CSV.parse(response.body).drop(1).map { |row| row.last.to_i }).to eq([included.id])

    get forge_buildings_path(format: :json), params: map_criteria
    expect(response.parsed_body.fetch('buildings').pluck('id')).to eq([included.id])

    download_csv census_summary_path(query.merge(format: :csv))
    rows = CSV.parse(response.body, headers: true)
    expect(rows.map { |row| row.values_at('split_value', 'recorded_value', 'percent_of_included') })
      .to contain_exactly(['Female', 'Black', '50.0'], ['Female', 'White', '50.0'], ['Male', 'Black', '100.0'])
    expect(rows.first.values_at('matching_records', 'included_records', 'blank_records', 'split_blank_records'))
      .to eq(%w[5 3 1 1])
    expect(rows.map { |row| row.values_at('split_value', 'recorded_value', 'percent_of_primary_value') })
      .to contain_exactly(['Female', 'Black', '50.0'], ['Female', 'White', '100.0'], ['Male', 'Black', '50.0'])
  end

  it 'switches between counts and within-race percentages for 1950 farm residents' do
    set_census_publication(1950, public: true)
    attributes = { first_name: 'Helen', last_name: 'Davis', locality: create(:locality), page_number: 1, page_side: 'A',
                   enum_dist: '1', family_id: '1', relation_to_head: 'Head', reviewed_at: Time.current }
    records = [['B', true], ['B', false], ['B', false], ['B', nil], *Array.new(4, ['W', false])]
    records.each_with_index do |(race, lives_on_farm), index|
      create(:census1950_record, **attributes, race:, lives_on_farm:, line_number: index + 1)
    end
    query = { year: 1950, facet: 'race', split_by: 'lives_on_farm' }

    get census_summary_path(query.merge(chart_mode: 'unsupported'))
    page = Nokogiri::HTML(response.body)
    modes = page.css('input[type="radio"][name="chart_mode"]')
    expect(modes.map { |input| input['value'] }).to eq(%w[grouped stacked percent])
    expect(page.css('label[for^="chart_mode_"]').map(&:text)).to eq(
      ['Compare counts', 'Totals and breakdown', 'Compare percentages']
    )
    expect(modes.find { |input| input.key?('checked') }['value']).to eq('percent')
    expect(page.css('tbody tr').map { |row| row.css('th, td').map(&:text) }).to contain_exactly(
      ['Black', '1 (33.33%)', '2 (66.67%)', '3'], ['White', '0 (0%)', '4 (100%)', '4']
    )
    chart, series = split_chart(response.body)
    expect(chart['data-census-summary-chart-mode']).to eq('percent')
    expect(series.transform_values { |values| values.transform_values { |value| value.round(2) } }).to eq(
      'Yes' => { 'Black' => 33.33, 'White' => 0 }, 'No' => { 'Black' => 66.67, 'White' => 100 }
    )

    get census_summary_path(query.merge(s: { race_in: ['B'] }))
    page = Nokogiri::HTML(response.body)
    expect(page.css('tbody tr').map { |row| row.css('th, td').map(&:text) }).to eq([
      ['Black', '1 (33.33%)', '2 (66.67%)', '3']
    ])

    %w[stacked grouped].each do |mode|
      get census_summary_path(query.merge(chart_mode: mode))
      chart, series = split_chart(response.body)
      expect(chart['data-census-summary-chart-mode']).to eq(mode)
      expect(chart['data-census-summary-chart-axis-title']).to eq('Records')
      expect(series).to eq(
        'Yes' => { 'Black' => 1, 'White' => 0 }, 'No' => { 'Black' => 2, 'White' => 4 }
      )
    end
  end

  it 'paginates charts without limiting the table, numeric sort, or CSV' do
    attributes = { reviewed_at: Time.current, sex: 'F' }
    places = %w[Belgium Canada Denmark England France Germany Greece Ireland Italy Mexico Norway Russia Sweden]
    places.each { |pob| create(:census1910_record, **attributes, pob:) }
    create(:census1910_record, **attributes, pob: 'Italy')
    query = { year: 1910, facet: 'pob', split_by: 'sex', order: 'count_desc', chart_mode: 'stacked' }

    get census_summary_path(query)
    page = Nokogiri::HTML(response.body)
    sorted_places = ['Italy', *(places - ['Italy'])]
    expect(split_chart(response.body).last.fetch('Female').keys).to eq(sorted_places.first(12))
    expect(page.css('tbody th').map(&:text)).to eq(sorted_places)

    get page.at_css('nav[aria-label="Summary chart categories"] a[rel="next"]')['href']
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="chart_mode"][checked]')['value']).to eq('stacked')
    expect(split_chart(response.body).last).to eq('Female' => { 'Sweden' => 1 })
    expect(page.css('tbody th').map(&:text)).to eq(sorted_places)

    download_csv census_summary_path(query.merge(format: :csv, chart_page: 2))
    expect(CSV.parse(response.body, headers: true).map { |row| row['recorded_value'] }).to eq(places)
  end

  it 'offers Summary in the census toolbar even when the retired setting is off' do
    Setting.add_census_summaries_setting
    Setting.find_by!(key: 'census_summaries_enabled').update!(value: '0')

    get census_records_path(year: 1910)
    html = Nokogiri::HTML(response.body)
    header_links = html.css('#main-header a').map { |link| link.text.strip }
    expect(header_links).to include('1910 US Census')
    expect(header_links).not_to include('Census Summaries')
    switch = html.at_css('.pills [aria-label="Census view"]')
    expect(switch.at_css('[aria-current="page"]').text).to eq('List')
    summary = switch.css('a').find { |link| link.text == 'Summary' }
    get summary['href']

    expect(response).to have_http_status(:ok)
  end

  it 'allows summaries for a private census only after signing in', :signed_out do
    set_census_publication(1910, public: false, private: true)
    path = census_summary_path(year: 1910, facet: 'race')

    get path
    expect(response).to redirect_to(new_user_session_path)

    administrator = create(:administrator)
    post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }

    get path
    expect(response).to have_http_status(:ok)

    set_census_publication(1910, private: false)

    get path
    expect(response).to redirect_to(root_path)
  end

  it 'opens the full summary results without restoring or replacing the current census search', :signed_out do
    administrator = create(:administrator)
    post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }
    create(:census1910_record, sex: 'F')
    create(:census1910_record, sex: 'M')
    search_params = { s: { sex_in: ['F'] }, f: %w[name sex] }
    get census_search_path(year: 1910), params: search_params
    expect(response.body).to include('1 matching record')

    get census_summary_path(year: 1910, facet: 'sex')
    link = Nokogiri::HTML(response.body).css('a').find { |candidate| candidate.text == 'List' }
    get link['href']

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('2 matching records')
    get census_records_path(year: 1910)
    expect(response).to have_http_status(:redirect)
    expect(Rack::Utils.parse_nested_query(URI.parse(response.location).query)).to include(
      's' => { 'sex_in' => ['F'] }
    )
    expect(Rack::Utils.parse_nested_query(URI.parse(response.location).query)).not_to have_key('f')
  end

  it 'keeps the List scope in the Summary form without rendering the scope buttons', :signed_out do
    administrator = create(:administrator)
    post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }

    get census_search_path(year: 1910, scope: 'unreviewed')
    list = Nokogiri::HTML(response.body)
    expect(list.at_css('input[type="radio"][name="scope"][value="unreviewed"][checked]')).to be_present
    get list.at_css('[aria-label="Census view"]').css('a').find { |link| link.text == 'Summary' }['href']

    form = Nokogiri::HTML(response.body).at_css('form#new_s')
    expect(form.css('input[type="radio"][name="scope"]')).to be_empty
    expect(form.at_css('input[type="hidden"][name="scope"]')['value']).to eq('unreviewed')

    filter_row = form.at_css('#attribute-filters').parent
    get filter_row.at_css('a[aria-label="Remove Not Reviewed filter"]')['href']
    form = Nokogiri::HTML(response.body).at_css('form#new_s')
    expect(form.css('input[name="scope"]')).to be_empty
    expect(form.at_css('a[aria-label="Remove Not Reviewed filter"]')).to be_nil
  end

  it 'opens exactly the reviewed records with blank sex within the selected locality and page' do
    allow(DetailPages::Cache).to receive(:enabled?).and_return(false)
    locality = create(:locality)
    attributes = { locality:, page_number: 3, reviewed_at: Time.current }
    blank = create(:census1910_record, **attributes, sex: nil)
    whitespace = create(:census1910_record, **attributes)
    whitespace.update_column(:sex, " \t")
    create(:census1910_record, **attributes, sex: 'F')
    create(:census1910_record, **attributes.merge(page_number: 4), sex: nil)
    create(:census1910_record, **attributes.merge(locality: create(:locality)), sex: nil)
    create(:census1910_record, **attributes.merge(reviewed_at: nil), sex: nil)

    get census_summary_path(year: 1910, facet: 'sex', summary_locality: locality.id, s: { page_number_eq: '3' })
    blank_link = Nokogiri::HTML(response.body).at_css('a[aria-label="View records for Blank"]')['href']
    get blank_link

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('2 matching records', 'Sex: Blank')
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('form#new_s input[name="results"]')['value']).to eq('1')

    summary = page.css('a').find { |candidate| candidate.text == 'Summary' }
    get summary['href']
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('of 2 matching HistoryForge records', 'Sex: Blank')

    grid = page.at_css('#grid')
    get grid['data-results-url'], params: { from: 0, to: 100 }, headers: { 'Accept' => 'application/json' }
    rows = response.parsed_body
    expect(rows.map { |record| record.dig('name', 'id') }).to contain_exactly(blank.id, whitespace.id)
    detail_url = rows.first.dig('name', 'href')
    criteria = Rack::Utils.parse_nested_query(URI.parse(detail_url).query).fetch('navigation')
    get detail_url
    expect(response).to have_http_status(:ok)
    navigation = Nokogiri::HTML(response.body).at_css('nav[aria-label="Record navigation"]')
    neighbor = navigation.css('a').find { |candidate| candidate.text.strip == 'Next' }
    get neighbor['href'], params: { navigation: criteria }
    expect(response).to have_http_status(:see_other)
    expect(URI.parse(response.location).path).to eq(census_record_path(year: 1910, id: rows.last.dig('name', 'id')))
    expect(Rack::Utils.parse_nested_query(URI.parse(response.location).query).dig('navigation', 'summary_rows')).to eq(
      'sex' => 'blank'
    )

    return_link = navigation.css('a').find { |candidate| candidate.text.strip == 'Return to search' }
    get return_link['href'], params: { navigation: criteria }
    expect(response).to have_http_status(:see_other)
    expect(Rack::Utils.parse_nested_query(URI.parse(response.location).query)).to include('results' => '1')
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('2 matching records')

    removal = Nokogiri::HTML(response.body).at_css('a[aria-label="Remove Sex: Blank filter"]')['href']
    get removal
    expect(response.body).to include('3 matching records')
  end

  it 'matches recorded race codes, write-ins and unknown variants through the summary links' do
    black = create(:census1910_record, race: 'B', reviewed_at: Time.current)
    afghan = create(:census1910_record, race: 'Afghan', reviewed_at: Time.current)
    unknown = create(:census1910_record, race: 'unknown', reviewed_at: Time.current)
    legacy_unknown = create(:census1910_record, race: 'W', reviewed_at: Time.current)
    legacy_unknown.update_column(:race, 'Unk')
    create(:census1910_record, race: nil, reviewed_at: Time.current)
    create(:census1910_record, race: 'W', reviewed_at: Time.current)

    get census_summary_path(year: 1910, facet: 'race')
    html = Nokogiri::HTML(response.body)
    { 'Black' => [black.id], 'Afghan' => [afghan.id], 'Unknown' => [unknown.id, legacy_unknown.id] }.each do |label, ids|
      link = html.at_css("a[aria-label='View records for #{label}']")['href']
      get link
      get response.parsed_body.at_css('#grid')['data-results-url']

      expect(response.parsed_body.map { |record| record.dig('name', 'id') }).to match_array(ids)
    end
  end

  it 'offers a blank choice for coded string fields in advanced search' do
    attributes = { reviewed_at: Time.current }
    blank = create(:census1910_record, **attributes, sex: nil, race: nil)
    create(:census1910_record, **attributes, sex: 'F', race: 'W')

    get advanced_search_filters_census_records_path(year: 1910, format: :json)
    filters = response.parsed_body.fetch('filters')
    %w[sex race].each do |field|
      expect(filters.fetch(field).fetch('choices')).to include(['Left blank', 'blank'])
      get grid_census_records_path(year: 1910, format: :json), params: { s: { "#{field}_in" => ['blank'] } }
      expect(response.parsed_body.pluck('name').pluck('id')).to eq([blank.id])
    end
  end

  it 'edits record filters from the summary while keeping the selected field' do
    attributes = { reviewed_at: Time.current }
    create(:census1910_record, **attributes, sex: 'F', race: 'B')
    create(:census1910_record, **attributes, sex: 'M', race: 'W')

    get census_summary_path(year: 1910, facet: 'race')
    page = Nokogiri::HTML(response.body)
    form = page.at_css('form#new_s')
    expect(form['method']).to eq('get')
    expect(form.at_css('#facet option[selected]')['value']).to eq('race')
    expect(form.at_css('[data-bs-target="#newAttributeFilter"]').text.strip).to eq('Add/edit filters')
    expect(form.at_css('#newAttributeFilter [data-filter-condition-template]')).to be_present

    get form['action'], params: { facet: 'race', s: { sex_in: ['F'] } }
    expect(response).to have_http_status(:ok)
    filtered = Nokogiri::HTML(response.body)
    expect(filtered.at_css('#facet option[selected]')['value']).to eq('race')
    expect(filtered.css('tbody th').map(&:text)).to eq(['Black'])
    expect(filtered.css('form#new_s input[name="s[sex_in][]"]').map { |input| input['value'] }).to eq(['F'])
  end

  it 'maps only buildings linked to records in the selected summary row and filters' do
    set_census_publication(1900, public: true)
    locality = create(:locality)
    other_locality = create(:locality)
    attributes = { locality:, sex: 'F', pob: 'Belgium', reviewed_at: Time.current }
    included = create(:building, :reviewed, locality:)
    record = create(:census1900_record, **attributes, building: included)
    [{ pob: 'France' }, { sex: 'M' }, { locality: other_locality }, { reviewed_at: nil }].each do |exclusions|
      excluded = attributes.merge(exclusions)
      building = create(:building, :reviewed, locality: excluded.fetch(:locality))
      create(:census1900_record, **excluded, building:)
    end

    get census_summary_path(year: 1900, facet: 'pob', summary_locality: locality.id, s: { sex_in: ['F'] })
    row = Nokogiri::HTML(response.body).at_css('a[aria-label="View records for Belgium"]')['href']
    get row
    grid_page = Nokogiri::HTML(response.body)
    expect(grid_page.at_css('.pills #search-map').text.strip).to eq('Map')
    expect(grid_page.at_css('form#new_s input[name="summary_rows[pob]"]')['value']).to eq('value:Belgium')

    results_url = grid_page.at_css('#grid')['data-results-url']
    get results_url, params: { from: 0, to: 100 }, headers: { 'Accept' => 'application/json' }
    expect(response.parsed_body.map { |item| item.dig('name', 'id') }).to eq([record.id])

    filters = Rack::Utils.parse_nested_query(URI.parse(row).query)
    get forge_buildings_path(format: :json), params: { people: 1900, peopleParams: filters.fetch('s'),
                                                       summary_rows: filters.fetch('summary_rows') }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('buildings').pluck('id')).to eq([included.id])
    expect(response.parsed_body.dig('meta', 'info')).to eq('Found 1 person in 1 building.')
  end

  it 'switches years with the selected summary field and compatible filters' do
    set_census_publication(1920, public: true)
    set_census_publication(1950, public: true)
    locality = create(:locality)
    settings = { locality_id_in: [locality.id], race_in: ['Mu'], sex_in: ['F'], page_number_eq: '2',
                 ward_eq: '', creation_date_range: 'all' }
    get census_summary_path(year: 1910, facet: 'race', s: settings, scope: 'on')

    nav = Nokogiri::HTML(response.body).at_css('nav[aria-label="Census summary years"]')
    jump = nav.css('.dropdown-item[href]').find { |link| link.text == '1950' }['href']
    expect(URI.parse(jump).path).to eq(census_summary_path(year: 1950))
    expect(nav.at_css('[rel="next"]').text).to include('1920')
    expect(nav.text).not_to include('1930')
    query = Rack::Utils.parse_nested_query(URI.parse(jump).query)
    expect(query['facet']).to eq('race')
    expect(query['s']).to eq('locality_id_in' => [locality.id.to_s], 'sex_in' => ['F'])
    expect(query['omitted_filters']).to eq('2')
    expect(query).not_to have_key('scope')

    get jump

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('2 filters did not carry over to 1950.')
    expect(Nokogiri::HTML(response.body).at_css('#facet option[selected]')['value']).to eq('race')
  end

  it 'omits enabled years that lack the selected field' do
    set_census_publication(1920, public: true)

    get census_summary_path(year: 1910, facet: 'language_spoken')

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css('nav[aria-label="Census summary years"]')).to be_nil
    expect(response.body).to include('Language Spoken is only available in 1910 among enabled summaries.')
    expect(response.body).to include('people age 10 or older who could speak English')
  end

  it 'carries locality filters and omits sheet filters without building the target year form' do
    set_census_publication(1920, public: true)
    locality = create(:locality)
    expect(CensusFiltersGenerator).not_to receive(:generate)

    get census_summary_path(year: 1910, facet: 'race', summary_locality: locality.id,
                            s: { page_number_eq: '2', page_side_eq: 'A' })

    expect(response).to have_http_status(:ok)
    nav = Nokogiri::HTML(response.body).at_css('nav[aria-label="Census summary years"]')
    jump = nav.css('.dropdown-item[href]').find { |link| link.text == '1920' }
    query = Rack::Utils.parse_nested_query(URI.parse(jump['href']).query)
    expect(query['s']).to eq('locality_id_in' => [locality.id.to_s])
    expect(query['omitted_filters']).to eq('2')
  end

  it 'names the selected locality and carries it into year links without changing the site locality' do
    set_census_publication(1920, public: true)
    city = create(:locality, name: 'City of Ithaca')
    town = create(:locality, name: 'Town of Caroline')
    create(:census1910_record, locality: city, race: 'B', reviewed_at: Time.current)
    create(:census1910_record, locality: town, race: 'W', reviewed_at: Time.current)

    get census_summary_path(year: 1910, facet: 'race', locality_slug: city.slug)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries for City of Ithaca')
    expect(html.at_css('#summary_locality')).to be_nil

    get census_summary_path(year: 1910, facet: 'race', summary_locality: town.id)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries for Town of Caroline')
    expect(html.css('table tbody th').map(&:text)).to eq(['White'])
    jump = html.at_css('nav[aria-label="Census summary years"] [rel="next"]')['href']
    expect(Rack::Utils.parse_nested_query(URI.parse(jump).query).dig('s', 'locality_id_in')).to eq([town.id.to_s])

    get census_summary_path(year: 1910, facet: 'race', summary_locality: 'all')
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries')
    expect(html.css('table tbody th').map(&:text)).to contain_exactly('White', 'Black')

    get census_summary_path(year: 1910, facet: 'race')
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries for City of Ithaca')

    get census_summary_path(year: 1910, facet: 'race', locality_slug: city.slug, s: { locality_id_in: [city.id] })
    submit_locality_form(set_locality_path(town), town.short_name)
    follow_redirect!
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries for Town of Caroline')
    expect(html.css('table tbody th').map(&:text)).to eq(['White'])

    submit_locality_form(reset_localities_path, 'Show All')
    follow_redirect!
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('h1').text).to eq('1910 Census Record Summaries')
    expect(html.css('table tbody th').map(&:text)).to contain_exactly('White', 'Black')
  end

  it 'preserves grid filters and reports the chart denominator separately from locality coverage' do
    locality = create(:locality)
    locality.census_coverages.create!(census_year: 1910, expected_records: 5,
                                      target_basis: 'Published population', source: 'Census Table 1')
    other_locality = create(:locality)
    create(:census1910_record, locality:, sex: 'F', race: 'B', reviewed_at: Time.current)
    create(:census1910_record, locality:, sex: 'F', race: 'unknown', reviewed_at: Time.current)
    create(:census1910_record, locality:, sex: 'F', race: nil, reviewed_at: Time.current)
    create(:census1910_record, locality:, sex: 'M', race: 'W', reviewed_at: Time.current)
    create(:census1910_record, locality:, sex: 'F', race: 'W', reviewed_at: nil)
    create(:census1910_record, locality: other_locality, sex: 'M', reviewed_at: Time.current)
    filters = { sex_in: ['F'] }

    get census_search_path(year: 1910), params: { s: filters }
    html = Nokogiri::HTML(response.body)
    summary_url = html.css('a').find { |link| link.text == 'Summary' }['href']
    expect(Rack::Utils.parse_nested_query(URI.parse(summary_url).query)['s']).to eq('sex_in' => ['F'])

    queries = []
    capture = ->(*args) { queries << args.last[:sql] if args.last[:sql].include?('FROM "census_1910_records"') }
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      get summary_url, params: { from: 0, to: 1 }
    end
    expect(response).to have_http_status(:ok)
    expect(queries.size).to eq(1)
    expect(queries.first).to include('GROUPING SETS')
    html = Nokogiri::HTML(response.body)
    expect(html.text).to include('5 transcribed / 5 expected', '4 reviewed', 'Census Table 1', 'Coverage unknown')
    totals = html.css('table tfoot tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(totals).to eq('Included in chart' => '1', 'Blank' => '1', 'Unknown' => '1', 'Matching records' => '3')
    chart = html.at_css('[id^="chart-"]')
    disclosure = html.css('details').find { |section| section.at_css('summary')&.text == 'About these results' }
    expect(chart <=> disclosure).to eq(-1)
    expect(html.at_css('table') <=> disclosure).to eq(-1)
    expect(disclosure['open']).to be_nil
    source = disclosure.at_css('details')
    expect(source['open']).to be_nil
    expect(source.at_css('summary').text).to include(locality.name, '5 transcribed / 5 expected')
    expect(source.text).to include('Census Table 1')
    expect(html.at_css('input[name="s[sex_in][]"]')['value']).to eq('F')
    csv = html.css('a').find { |link| link.text == 'Download matching records' }
    expect(csv['rel']).to eq('nofollow')
    csv_params = Rack::Utils.parse_nested_query(URI.parse(csv['href']).query)
    expect(csv_params['s']).to eq('sex_in' => ['F'])
    expect(csv_params['f']).to include('race')
    download_csv csv['href']
    expect(CSV.parse(response.body, headers: true).size).to eq(3)

    summary_csv = html.css('a').find { |link| link.text == 'Download CSV' }
    expect(summary_csv['rel']).to eq('nofollow')
    download_csv summary_csv['href']

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/csv')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    export = CSV.parse(response.body, headers: true)
    expect(export.size).to eq(1)
    expect(export.first.to_h).to include(
      'census_year' => '1910', 'field' => 'race', 'filters_json' => '{"sex_in":["F"]}',
      'matching_records' => '3', 'included_records' => '1', 'blank_records' => '1',
      'unknown_records' => '1', 'records' => '1', 'percent_of_included' => '100.0',
      'localities_with_coverage_targets' => '1', 'locality_count' => '2'
    )
  end

  it 'shows an ordered age distribution and counts unknown ages outside the denominator' do
    create(:census1910_record, age: 24, reviewed_at: Time.current)
    create(:census1910_record, age: 25, reviewed_at: Time.current)
    create(:census1910_record, age: 999, reviewed_at: Time.current)
    create(:census1910_record, age: nil, age_months: 7, reviewed_at: Time.current)
    one_year_old = create(:census1910_record, age: 1, age_months: 3, reviewed_at: Time.current)
    twelve_months_old = create(:census1910_record, age: nil, age_months: 12, reviewed_at: Time.current)

    get census_summary_path(year: 1910, facet: 'age_months')

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('An exploratory summary.', 'Chartkick["BarChart"]')
    expect(response.body).not_to include('Transcription coverage</h2>', 'Set up census coverage')
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('#facet option[selected]')['value']).to eq('age')
    expect(html.at_css('#facet option[value="age_months"]')).to be_nil
    rows = html.css('table tbody tr').to_h do |row|
      [row.at_css('th').text, row.at_css('td').text]
    end
    expect(rows.keys.first(3)).to eq(['Under 1 year', '1 - 4', '5 - 9'])
    expect(rows).to include('Under 1 year' => '1', '1 - 4' => '2', '20 - 24' => '1', '25 - 29' => '1', '135 - 139' => '0')
    totals = html.css('table tfoot tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(totals).to eq('Included in chart' => '5', 'Unknown' => '1', 'Matching records' => '6')
    csv = html.css('a').find { |link| link.text == 'Download matching records' }['href']
    expect(Rack::Utils.parse_nested_query(URI.parse(csv).query)['f']).to include('age', 'age_months')

    expect(html.at_css('a[aria-label="View records for 5 - 9"]')).to be_nil
    link = html.at_css('a[aria-label="View records for 1 - 4"]')['href']
    get link
    get response.parsed_body.at_css('#grid')['data-results-url']
    expect(response.parsed_body.map { |record| record.dig('name', 'id') }).to contain_exactly(one_year_old.id, twelve_months_old.id)
  end

  it 'shows administrators a coverage setup link when there are no targets for this census', :signed_out do
    CensusYears.each { |year| set_census_publication(year, private: year == 1910) }
    administrator = create(:administrator)
    post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }

    get census_summary_path(year: 1910, facet: 'race')

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Only this census year has summaries available.',
                                     'Enable access to another census year in Settings')
    notice = Nokogiri::HTML(response.body).at_css('.alert-secondary')
    expect(notice.text).to include('An exploratory summary.')
    setup_link = Nokogiri::HTML(response.body).css('a').find { |link| link.text == 'Set up census coverage' }
    expect(setup_link['href']).to eq(census_coverages_path)
    expect(setup_link.parent.text).to include('where the expected counts came from.')
  end

  it 'rejects unsupported summary fields' do
    get census_summary_path(year: 1910, facet: 'id')
    expect(response).to have_http_status(:bad_request)
  end

  it 'shows birth months in calendar order and accounts for the unknown code at the end' do
    set_census_publication(1900, public: true)
    create_list(:census1900_record, 2, birth_month: 12, reviewed_at: Time.current)
    create(:census1900_record, birth_month: 1, reviewed_at: Time.current)
    create(:census1900_record, reviewed_at: Time.current).update_column(:birth_month, 999)

    get census_summary_path(year: 1900, facet: 'birth_month')

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Chartkick["BarChart"]')
    html = Nokogiri::HTML(response.body)
    rows = html.css('table tbody tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(rows.keys).to eq(Date::MONTHNAMES.compact)
    expect(rows).to include('January' => '1', 'February' => '0', 'December' => '2')
    totals = html.css('table tfoot tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(totals).to eq('Included in chart' => '3', 'Unknown' => '1', 'Matching records' => '4')
  end

  it 'omits the field description for a self-explanatory field' do
    create(:census1910_record, sex: 'F', reviewed_at: Time.current)

    get census_summary_path(year: 1910, facet: 'sex')

    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('#facet option[selected]')['value']).to eq('sex')
    expect(html.at_css('.summary-field-description')).to be_nil
  end

  it 'shows 1900 school attendance in month order with blanks and outliers accounted for' do
    set_census_publication(1900, public: true)
    [9, 9, 0, nil].each do |months|
      create(:census1900_record, attended_school: months, reviewed_at: Time.current)
    end
    outlier = create(:census1900_record, attended_school: 99, reviewed_at: Time.current)

    get census_summary_path(year: 1900, facet: 'attended_school')

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Months of School Attendance', 'Chartkick["BarChart"]')
    html = Nokogiri::HTML(response.body)
    hint = html.at_css('p.summary-field-description')
    expect(hint.text).to include('Months of school attendance during the year ending June 1, 1900.')
    rows = html.css('table tbody tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(rows.keys).to eq((0..12).map(&:to_s))
    expect(rows).to include('0' => '1', '9' => '2')
    totals = html.css('table tfoot tr').to_h { |row| [row.at_css('th').text, row.at_css('td').text] }
    expect(totals).to eq('Included in chart' => '3', 'Blank' => '1', 'Outside the chart range' => '1', 'Matching records' => '5')

    link = html.at_css('a[aria-label="View records for Outside the chart range"]')['href']
    get link
    get response.parsed_body.at_css('#grid')['data-results-url']
    expect(response.parsed_body.map { |record| record.dig('name', 'id') }).to eq([outlier.id])
  end

  it 'orders counts numerically, text alphabetically, and education codes by grade' do
    [10, 10, 2].zip(%w[Teacher Teacher Baker]).each do |years, occupation|
      create(:census1910_record, years_married: years, occupation:, reviewed_at: Time.current)
    end
    get census_summary_path(year: 1910, facet: 'years_married')
    expect(Nokogiri::HTML(response.body).css('tbody th').map(&:text)).to eq(%w[2 10])

    get census_summary_path(year: 1910, facet: 'occupation')
    expect(Nokogiri::HTML(response.body).css('tbody th').map(&:text)).to eq(%w[Baker Teacher])

    set_census_publication(1940, public: true)
    %w[C-1 H-1 8].each { |grade| create(:census1940_record, grade_completed: grade, reviewed_at: Time.current) }
    get census_summary_path(year: 1940, facet: 'grade_completed')
    expect(Nokogiri::HTML(response.body).css('tbody th').map(&:text)).to eq(['8', 'H-1 or 9', 'C-1'])
  end

  it 'sorts the summary table by record count and restores the recorded value order' do
    create_list(:census1910_record, 10, years_married: 3, reviewed_at: Time.current)
    create_list(:census1910_record, 2, years_married: 10, reviewed_at: Time.current)
    create(:census1910_record, years_married: 2, reviewed_at: Time.current)

    get census_summary_path(year: 1910, facet: 'years_married')
    page = Nokogiri::HTML(response.body)
    expect(page.css('tbody th').map(&:text)).to eq(%w[2 3 10])

    directions = { 'ascending' => %w[2 10 3], 'descending' => %w[3 10 2] }
    2.times do
      sort_link = page.css('thead a').find { |link| link.text.include?('Records') }
      get sort_link['href']
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      direction = page.at_css('thead th[aria-sort]')['aria-sort']
      expect(page.css('tbody th').map(&:text)).to eq(directions.delete(direction))
    end

    reset_link = page.css('thead a').find { |link| link.text.include?('Recorded value') }
    get reset_link['href']
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('tbody th').map(&:text)).to eq(%w[2 3 10])
  end

  it 'explains why blanks in a supplemental field cannot be treated as missing answers' do
    set_census_publication(1950, public: true)
    get census_summary_path(year: 1950, facet: 'highest_grade')

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('This field was asked only of certain people.')
    expect(response.body).to include('No matching records have a usable value for this field.')
  end

  it 'shows the selected field explanation as plain text above its charts' do
    create(:census1910_record, reviewed_at: Time.current)
    explanation = 'Values are grouped as recorded. <strong>Example</strong>'
    allow(Census1910FormFields).to receive(:options_for).and_call_original
    allow(Census1910FormFields).to receive(:options_for).with(:race).and_wrap_original do |original, field|
      original.call(field).merge(demographics_explanation: explanation)
    end

    get census_summary_path(year: 1910, facet: 'race')

    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    paragraph = html.at_css('p.demographics-explanation')
    expect(paragraph.text).to eq(explanation)
    expect(paragraph.element_children).to be_empty
    expect(paragraph.next_element['id']).to start_with('chart-')

    get census_summary_path(year: 1910, facet: 'occupation')

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css('.demographics-explanation')).to be_nil
  end

  it 'shows the selected field explanation as plain text above its charts' do
    create(:census1910_record, reviewed_at: Time.current)
    explanation = 'Values are grouped as recorded. <strong>Example</strong>'
    allow(Census1910FormFields).to receive(:options_for).and_call_original
    allow(Census1910FormFields).to receive(:options_for).with(:race).and_wrap_original do |original, field|
      original.call(field).merge(demographics_explanation: explanation)
    end

    get census_summary_path(year: 1910, facet: 'race')

    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    paragraph = html.at_css('p.demographics-explanation')
    expect(paragraph.text).to eq(explanation)
    expect(paragraph.element_children).to be_empty
    expect(paragraph.next_element['id']).to start_with('chart-')

    get census_summary_path(year: 1910, facet: 'occupation')

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css('.demographics-explanation')).to be_nil
  end

  def split_chart(html)
    chart = Nokogiri::HTML(html).at_css('[data-controller="census-summary-chart"]')
    series = JSON.parse(chart['data-census-summary-chart-series'])
    by_label = series.fetch('datasets').to_h do |entry|
      [entry.fetch('label'), series.fetch('labels').zip(entry.fetch('data')).to_h]
    end
    [chart, by_label]
  end

  def submit_locality_form(path, label)
    header = Nokogiri::HTML(response.body).at_css('#main-header')
    expect(header.at_css("a[href^='#{path}']")).to be_nil
    form = header.at_css("form[method='post'][action='#{path}']")
    expect(form.at_css('button[type="submit"]').text).to eq(label)
    params = form.css('input[type="hidden"]').to_h { |input| [input['name'], input['value']] }
    expect(params).to include('_method' => 'put')
    post(path, params:)
    expect(response).to have_http_status(:see_other)
  end
end
