# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search persistence over HTTP', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  def query(url)
    Rack::Utils.parse_nested_query(URI.parse(url).query)
  end

  def grid_url(response)
    Nokogiri::HTML(response.body).at_css('#grid')['data-results-url']
  end

  def csv_url(response)
    Nokogiri::HTML(response.body).at_css('a[data-grid-csv]')&.[]('href')
  end

  def apply_columns(path, **params)
    post(path, params:)
    expect(response).to have_http_status(:see_other)
    expect(query(response.location)).not_to have_key('f')
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it 'downloads every matching People row in grid order despite a supplied row range' do
    sign_in create(:active_user)
    locality = create(:locality)
    people = (1800..1902).map do |year|
      create(:person, last_name: 'Smith', birth_year: year, localities: [locality])
    end
    create(:person, last_name: 'Smith')
    fields = %w[birth_year name]
    apply_columns(columns_people_path, f: fields)
    criteria = {
      locality_slug: locality.slug,
      s: { names_last_name_eq: 'Smith' },
      sort: { '0' => { colId: 'birth_year', sort: 'desc' } }
    }
    get people_path, params: criteria
    results = grid_url(response)
    csv = csv_url(response)

    grid_rows = [[0, 100], [100, 200]].flat_map do |from, to|
      get results, params: { from:, to: }
      expect(response).to have_http_status(:ok)
      response.parsed_body
    end
    grid_ids = grid_rows.map { |row| row.dig('name', 'id') }
    navigation = query(grid_rows[99].dig('name', 'href')).fetch('navigation')
    get next_person_path(grid_ids[99], navigation:)
    expect(response).to redirect_to(grid_rows[100].dig('name', 'href'))

    download_csv csv, from: 100, to: 101
    expect(response).to have_http_status(:ok)
    rows = CSV.parse(response.body)
    expect(rows.first).to eq((fields + ['id']).map { |field| Translator.label(Person, field) })
    expect(rows.drop(1).map { |row| row.last.to_i }).to eq(grid_ids)
    expect(grid_ids).to eq(people.reverse.map(&:id))
    expect(session[:locality]).to eq(locality.id)

    get people_path
    expect(response).to have_http_status(:redirect)
    expect(query(response.location)).to include(JSON.parse(criteria.except(:locality_slug).to_json))
    follow_redirect!
    expect(query(grid_url(response)).fetch('f')).to eq(fields)
  end

  [false, true].each do |authenticated|
    context(authenticated ? 'signed in' : 'as a guest') do
      before do
        if authenticated
          user = create(:active_user)
          post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
        end
      end

      it "renders filter-only People links and pins each tab's grid and CSV to its displayed columns" do
        older = create(:person, birth_year: 1850)
        newer = create(:person, birth_year: 1900)
        outside_search = create(:person, birth_year: 1950)
        criteria = {
          s: { birth_year_in: %w[1850 1900] },
          sort: { '0' => { colId: 'birth_year', sort: 'desc' } }
        }
        fields = %w[name birth_year]
        apply_columns(columns_people_path, f: fields)

        get people_path, params: criteria
        expect(response).to have_http_status(:ok)
        results = grid_url(response)
        csv = csv_url(response)
        expect(URI.parse(results).path).to eq(grid_people_path(format: :json))
        expect(query(results)).to include(JSON.parse(criteria.to_json).merge('f' => fields))
        if authenticated
          expect(query(csv)).to include(JSON.parse(criteria.to_json).merge('f' => fields))
        else
          expect(csv).to be_nil
        end

        apply_columns(columns_people_path(**criteria), f: %w[name description birth_year])
        expect(query(grid_url(response))).to include(
          JSON.parse(criteria.to_json).merge('f' => %w[name description birth_year])
        )

        get results, params: { from: 0, to: 1 }, headers: { 'Accept' => 'application/json' }
        expect(response).to have_http_status(:ok)
        first_row = response.parsed_body.sole
        expect(first_row.dig('name', 'id')).to eq(newer.id)
        expect(first_row.fetch('birth_year')).to eq(1900)
        get results, params: { from: 1, to: 2 }, headers: { 'Accept' => 'application/json' }
        second_row = response.parsed_body.sole.fetch('name')
        expect(second_row.fetch('id')).to eq(older.id)

        navigation = query(first_row.dig('name', 'href')).fetch('navigation')
        get next_person_path(newer, navigation:)
        expect(response).to redirect_to(second_row.fetch('href'))

        if authenticated
          download_csv csv
          expect(response).to have_http_status(:ok)
          expect(CSV.parse(response.body)).to match([
            [Translator.label(Person, 'name'), Translator.label(Person, 'birth_year'), Translator.label(Person, 'id')],
            [anything, '1900', newer.id.to_s],
            [anything, '1850', older.id.to_s]
          ])
        end

        get grid_people_path(format: :json), params: { s: { birth_year_eq: '1950' }, f: ['name'] }
        expect(response.parsed_body.sole.dig('name', 'id')).to eq(outside_search.id)

        get people_path
        expect(response).to have_http_status(:redirect)
        expect(query(response.location)).to include(JSON.parse(criteria.to_json))
        expect(query(response.location)).not_to have_key('f')
        follow_redirect!
        expect(query(grid_url(response)).fetch('f')).to eq(%w[name description birth_year])
      end

      it 'honors a legacy People link for one visit and keeps saved columns when resetting the search' do
        fields = %w[name description locality_ids]
        apply_columns(columns_people_path, f: fields)
        criteria = { s: { birth_year_eq: '1900' } }

        get people_path, params: criteria.merge(f: %w[name birth_year])
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response)).fetch('f')).to eq(%w[name birth_year])
        get people_path, params: criteria.merge(f: '')
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response)).fetch('f')).to eq(PersonSearch.new.default_fields)
        get people_path, params: criteria
        expect(query(grid_url(response)).fetch('f')).to include(*fields)

        get people_path, params: { reset: '1' }
        expect(response).to redirect_to(people_path)
        follow_redirect!
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response))).to include('f' => fields)
        expect(query(grid_url(response))).not_to have_key('s')
      end

      it 'restores default Building columns without changing the active filters' do
        fields = %w[name year_earliest]
        criteria = { s: { year_earliest_eq: '1840' } }
        apply_columns(columns_buildings_path, f: fields)

        get buildings_path, params: criteria
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response))).to include('f' => fields, 's' => { 'year_earliest_eq' => '1840' })

        apply_columns(columns_buildings_path(**criteria), columns_action: 'defaults', f: fields)
        expect(query(grid_url(response))).to include(
          'f' => BuildingSearch.new.default_fields + ['year_earliest'], 's' => { 'year_earliest_eq' => '1840' }
        )

        get buildings_path, params: criteria
        expect(query(grid_url(response)).fetch('f')).to eq(BuildingSearch.new.default_fields + ['year_earliest'])
      end

      it 'keeps column preferences separate for each Census year' do
        fields_1930 = %w[name occupation industry]
        fields_1940 = %w[name sex]
        apply_columns(columns_census_records_path(year: 1930), f: fields_1930)
        apply_columns(columns_census_records_path(year: 1940), f: fields_1940)

        sheet = { s: { enum_dist_eq: '1', page_number_eq: '1', page_side_eq: 'A' } }
        get census_search_path(year: 1930), params: sheet
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response))).to include('s' => sheet[:s].stringify_keys)
        expect(query(grid_url(response)).fetch('f')).to include(*fields_1930)

        apply_columns(columns_census_records_path(year: 1930, **sheet))
        expect(query(grid_url(response)).fetch('f')).to include('census_scope', 'street_address')
        get census_records_path(year: 1940)
        expect(response).to have_http_status(:ok)
        expect(query(grid_url(response)).fetch('f')).to eq(fields_1940)
      end

      it 'restores Census filters in the newly selected locality' do
        first_locality = create(:locality)
        selected_locality = create(:locality)
        create(:census1910_record, locality: first_locality, last_name: 'Brown', reviewed_at: Time.current)
        matching = create(:census1910_record, locality: selected_locality, last_name: 'Brown', reviewed_at: Time.current)
        create(:census1910_record, locality: selected_locality, last_name: 'Jones', reviewed_at: Time.current)
        search = { s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }

        get census_search_path(year: 1910), params: search.merge(locality_slug: first_locality.slug)
        expect(response).to have_http_status(:ok)
        put set_locality_path(selected_locality)

        get census_records_path(year: 1910)
        expect(response).to redirect_to(census_search_path(year: 1910, **search))
        follow_redirect!
        expect(response).to have_http_status(:ok)

        headers = Nokogiri::HTML(response.body).css('#main-header a.dropdown-toggle').map { |link| link.text.strip }
        expect(headers).to include(selected_locality.short_name)
        get grid_url(response), params: { from: 0, to: 10 }, headers: { 'Accept' => 'application/json' }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.map { |row| row.dig('name', 'id') }).to eq([matching.id])
      end

      it "does not restore one visitor's search or columns for another visitor" do
        apply_columns(columns_people_path, f: %w[name birth_year])
        get people_path, params: { s: { birth_year_eq: '1900' } }

        other = open_session
        if authenticated
          other_user = create(:active_user)
          other.post user_session_path, params: { user: { email: other_user.email, password: 'b1g_sekrit' } }
        end
        other.get people_path
        expect(other.response).to have_http_status(:ok)
        expect(query(grid_url(other.response)).fetch('f')).to eq(PersonSearch.new.default_fields)
      end
    end
  end

  it 'ignores an older saved Census locality selection but keeps a locality search filter' do
    old_locality = create(:locality)
    selected_locality = create(:locality)
    first, second = create_list(:census1910_record, 2, locality: selected_locality, reviewed_at: Time.current)
    user = create(:active_user)
    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }

    search = { s: { locality_id_in: [selected_locality.id.to_s] }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    user.search_params.create!(model: 'nineteen_ten', params: search.merge(locality_slug: old_locality.slug))
    put set_locality_path(selected_locality)

    get next_census_record_path(year: 1910, id: first.id)
    expect(response).to redirect_to(census_record_path(year: 1910, id: second.id, navigation: search.merge(results: '1')))

    get census_records_path(year: 1910)
    expect(response).to redirect_to(census_search_path(year: 1910, **search))

    explicit = search.merge(results: '1', locality_slug: old_locality.slug)
    get return_to_search_census_record_path(year: 1910, id: first.id), params: { navigation: explicit }
    expect(response).to redirect_to(census_search_path(year: 1910, **explicit))
  end

  it 'keeps saved People columns and filters after signing in again' do
    user = create(:active_user)
    credentials = { user: { email: user.email, password: 'b1g_sekrit' } }
    post user_session_path, params: credentials

    fields = %w[name description locality_ids]
    apply_columns(columns_people_path, f: fields)
    get people_path, params: { s: { birth_year_eq: '1900' } }

    delete destroy_user_session_path
    post user_session_path, params: credentials
    get people_path
    expect(response).to have_http_status(:redirect)
    expect(query(response.location)).to include('s' => { 'birth_year_eq' => '1900' })
    expect(query(response.location)).not_to have_key('f')
    follow_redirect!
    expect(query(grid_url(response)).fetch('f')).to include(*fields)
  end
end
