# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search result navigation', type: :request do
  include Devise::Test::IntegrationHelpers

  def navigation_links
    page = Nokogiri::HTML(response.body)
    [
      page.at_css('a:has(.fa-chevron-left)')&.[]('href'),
      page.at_css('a:has(.fa-chevron-right)')&.[]('href'),
    ]
  end

  def navigation_paths
    navigation_links.map { |link| URI.parse(link).path if link }
  end

  it 'follows the unfiltered Buildings grid in the selected sort order' do
    earlier = create(:building, :reviewed, name: 'Alpha')
    middle = create(:building, :reviewed, name: 'Bravo')
    later = create(:building, :reviewed, name: 'Charlie')
    create(:building, name: 'Delta')

    get buildings_path(format: :json), params: { from: 1, to: 2, sort: { '0' => { colId: 'name', sort: 'desc' } } }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole.fetch('street_address')
    expect(row.fetch('id')).to eq(middle.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    expect(URI.parse(previous).path).to eq(building_path(later))
    expect(URI.parse(following).path).to eq(building_path(earlier))

    get previous
    expect(response).to have_http_status(:ok)
    expect(navigation_links).to eq([nil, row.fetch('href')])
  end

  it 'skips unreadable neighbors when a signed-in reader navigates between buildings' do
    earlier = create(:building, :reviewed, name: 'Alpha')
    create(:building, name: 'Bravo')
    later = create(:building, :reviewed, name: 'Charlie')
    sign_in create(:active_user)

    get buildings_path(format: :json), params: { from: 0, to: 1, sort: { '0' => { colId: 'name', sort: 'asc' } } }
    row = response.parsed_body.sole.fetch('street_address')
    expect(row.fetch('id')).to eq(earlier.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    expect(previous).to be_nil
    expect(URI.parse(following).path).to eq(building_path(later))
  end

  it 'deduplicates buildings with multiple matching addresses' do
    street = { name: 'Cayuga', prefix: nil, suffix: 'St' }
    alpha = create(:building, :reviewed, name: 'Alpha', addresses: [
                     build(:address, **street, house_number: '10', is_primary: true),
                     build(:address, **street, house_number: '12', is_primary: false),
                   ])
    bravo = create(:building, :reviewed, name: 'Bravo', addresses: [build(:address, **street, house_number: '20')])

    %w[name street_address].each do |column|
      navigation = { results: '1', s: { street_name_eq: 'Cayuga' }, sort: { '0' => { colId: column, sort: 'asc' } } }
      get building_path(alpha, navigation:)
      expect(response).to have_http_status(:ok)
      expect(navigation_paths).to eq([nil, building_path(bravo)])

      get navigation_links.last
      expect(response).to have_http_status(:ok)
      expect(navigation_paths).to eq([building_path(alpha), nil])
    end
  end

  it 'keeps building navigation within the nearby search limit' do
    buildings = create_list(:building, 6, :reviewed, lat: -42.50002, lon: 71.20002)
    navigation = { results: '1', near: '-42.5+71.2', sort: { '0' => { colId: 'id', sort: 'asc' } } }

    get building_path(buildings[4], navigation:)
    expect(response).to have_http_status(:ok)
    expect(navigation_paths).to eq([building_path(buildings[3]), nil])

    get building_path(buildings[5], navigation:)
    expect(response).to have_http_status(:ok)
    expect(navigation_links).to eq([nil, nil])
  end

  it 'filters building neighbors by readable Census residents' do
    first, hidden, last = create_list(:building, 3, :reviewed)
    create(:census1910_record, building: first, last_name: 'Brown', reviewed_at: Time.current)
    create(:census1910_record, building: hidden, last_name: 'Brown', reviewed_at: nil)
    create(:census1910_record, building: last, last_name: 'Brown', reviewed_at: Time.current)
    navigation = { results: '1', people: '1910', peopleParams: { last_name_eq: 'Brown' },
                   sort: { '0' => { colId: 'id', sort: 'asc' } } }

    get building_path(first, navigation:)
    expect(response).to have_http_status(:ok)
    expect(navigation_paths).to eq([nil, building_path(last)])
  end

  it 'uses the first matching name in each sort direction when a person appears more than once' do
    duplicate = create(:person, first_name: 'Adam', last_name: 'Smith')
    create(:person_name, person: duplicate, first_name: 'Zoe', last_name: 'Smith')
    bob = create(:person, first_name: 'Bob', last_name: 'Smith')
    carol = create(:person, first_name: 'Carol', last_name: 'Smith')

    { 'asc' => [bob, carol], 'desc' => [carol, bob] }.each do |direction, (middle, last)|
      navigation = { results: '1', s: { names_last_name_eq: 'Smith' }, sort: { '0' => { colId: 'name', sort: direction } } }
      get person_path(middle, navigation:)
      expect(response).to have_http_status(:ok)
      expect(navigation_paths).to eq([person_path(duplicate), person_path(last)])

      get navigation_links.last
      expect(response).to have_http_status(:ok)
      expect(navigation_paths).to eq([person_path(middle), nil])
    end
  end

  it 'serves crawled people and buildings without looking up neighbors' do
    navigation = { results: '1', sort: { '0' => { colId: 'id', sort: 'asc' } } }
    people = create_list(:person, 2)
    buildings = create_list(:building, 2, :reviewed)
    [people, buildings].each do |first, second|
      get polymorphic_path(first, navigation:)
      expect(navigation_paths).to eq([nil, polymorphic_path(second)])
    end

    expect(SearchNavigationNeighbors).not_to receive(:new)
    [people.first, buildings.first].each do |first|
      get polymorphic_path(first, navigation:), headers: { 'User-Agent' => 'Googlebot' }
      expect(response).to have_http_status(:ok)
      expect(navigation_links).to eq([nil, nil])
    end
  end

  def get_census_navigation(path, headers: {}, **params)
    get path, params: params.merge(record_fragment: 'navigation'),
              headers: headers.merge('Turbo-Frame' => 'census-record-navigation')
  end

  it 'keeps Census filters, scope, and sorting when moving between records' do
    reviewed_at = 1.day.ago
    youngest = create(:census1910_record, reviewed_at:, age: 20, last_name: 'Brown')
    middle = create(:census1910_record, reviewed_at:, age: 30, last_name: 'Brown')
    oldest = create(:census1910_record, reviewed_at:, age: 40, last_name: 'Brown')
    create(:census1910_record, reviewed_at:, age: 35, last_name: 'Brown', building: create(:building, :reviewed))
    create(:census1910_record, reviewed_at:, age: 35, last_name: 'Jones')

    get census_records_path(year: 1910, format: :json), params: {
      from: 1, to: 2, scope: 'unhoused', s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'age', sort: 'desc' } },
    }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole.fetch('name')
    expect(row.fetch('id')).to eq(middle.id)

    get_census_navigation row.fetch('href')
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    expect(URI.parse(previous).path).to eq(census_record_path(year: 1910, id: oldest.id))
    expect(URI.parse(following).path).to eq(census_record_path(year: 1910, id: youngest.id))

    get_census_navigation following
    expect(response).to have_http_status(:ok)
    expect(navigation_links).to eq([row.fetch('href'), nil])
  end

  it 'uses portable PostgreSQL syntax for Census sheet navigation' do
    sheet = { reviewed_at: 1.day.ago, enum_dist: '171', page_number: 8, page_side: 'A' }
    first, middle, last = create_list(:census1920_record, 3, **sheet)
    create(:census1920_record, **sheet.merge(page_side: 'B'))
    navigation = { results: '1', s: { enum_dist_eq: '171', page_number_eq: '8', page_side_eq: 'A' } }
    queries = []
    capture = ->(*args) do
      payload = args.last
      queries << payload[:sql] if payload[:name] == 'Search navigation'
    end

    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      get_census_navigation census_record_path(year: 1920, id: middle.id, navigation:)
    end

    expect(response).to have_http_status(:ok)
    expect(navigation_paths).to eq([census_record_path(year: 1920, id: first.id), census_record_path(year: 1920, id: last.id)])
    expect(queries.sole).to match(/\bWITH candidates AS\s*\(/i)
  end

  it 'preserves the Census grid context through editing and a failed save' do
    sign_in create(:administrator)
    youngest = create(:census1910_record, age: 20, last_name: 'Brown')
    middle = create(:census1910_record, age: 30, last_name: 'Brown')
    oldest = create(:census1910_record, age: 40, last_name: 'Brown')
    create(:census1910_record, age: 35, last_name: 'Jones')

    search = { 's' => { 'last_name_eq' => 'Brown' }, 'scope' => 'unhoused',
               'sort' => { '0' => { 'colId' => 'age', 'sort' => 'desc' } } }
    get census_records_path(year: 1910, format: :json), params: search.merge(from: 1, to: 2)
    row = response.parsed_body.sole.fetch('name')
    expect(row.fetch('id')).to eq(middle.id)

    show_path = row.fetch('href')
    get show_path
    edit_path = edit_census_record_path(year: 1910, id: middle.id)
    edit_link = Nokogiri::HTML(response.body).at_css("a[href^='#{edit_path}']")
    get edit_link['href']
    expect(response).to have_http_status(:ok)
    edit_page = Nokogiri::HTML(response.body)
    expect(edit_page.css('a').find { |link| link.text == 'View' }['href']).to eq(show_path)
    view_all = edit_page.css('a').find { |link| link.text == 'View All' }['href']
    expect(Rack::Utils.parse_nested_query(URI.parse(view_all).query)).to include(search)

    patch edit_page.at_css('form.simple_form')['action'], params: { census_record: { last_name: '' } }
    expect(response).to have_http_status(:unprocessable_content)
    retry_form = Nokogiri::HTML(response.body).at_css('form.simple_form')

    patch retry_form['action'], params: { census_record: { first_name: 'Bert' } }
    expect(response).to redirect_to(show_path)
    expect(middle.reload.first_name).to eq('Bert')
    follow_redirect!
    expect(navigation_links.map { |link| URI.parse(link).path }).to eq([
      census_record_path(year: 1910, id: oldest.id),
      census_record_path(year: 1910, id: youngest.id),
    ])

    patch retry_form['action'], params: { census_record: { last_name: 'Jones' } }
    expect(response).to redirect_to(show_path)
    follow_redirect!
    expect(navigation_links).to eq([nil, nil])
    breadcrumb = Nokogiri::HTML(response.body).at_css('nav[aria-label="breadcrumb"] a')['href']
    expect(breadcrumb).to eq(view_all)
  end

  it 'follows mixed Census sorting across blank values and tied rows' do
    reviewed_at = 1.day.ago
    older = create(:census1910_record, reviewed_at:, age: 40, last_name: 'Brown')
    tied = create_list(:census1910_record, 2, reviewed_at:, age: 30, last_name: 'Brown')
    same_age = create(:census1910_record, reviewed_at:, age: 30, last_name: 'Jones')
    missing_age = create(:census1910_record, reviewed_at:, age: nil, last_name: 'Jones')
    create(:census1910_record, reviewed_at: nil, age: nil, last_name: 'Brown')
    sort = { '0' => { colId: 'age', sort: 'desc' }, '1' => { colId: 'last_name', sort: 'asc' } }

    get census_records_path(year: 1910, format: :json), params: { from: 0, to: 10, sort: }
    rows = response.parsed_body.map { |row| row.fetch('name') }
    expect(rows.pluck('id')).to eq([missing_age, older, *tied, same_age].map(&:id))

    rows.each_with_index do |row, index|
      get_census_navigation row.fetch('href')
      expect(response).to have_http_status(:ok)
      expected_previous = rows[index - 1].fetch('href') if index.positive?
      expect(navigation_links).to eq([expected_previous, rows[index + 1]&.fetch('href')])
    end
  end

  it 'serves a crawled Census record without looking up or rendering neighbors' do
    reviewed_at = 1.day.ago
    first, second = create_list(:census1910_record, 2, reviewed_at:, last_name: 'Brown')
    navigation = { results: '1', s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    path = census_record_path(year: 1910, id: first.id, navigation:)

    get_census_navigation path
    expect(navigation_links.first).to be_nil
    expect(URI.parse(navigation_links.last).path).to eq(census_record_path(year: 1910, id: second.id))

    expect(SearchNavigationNeighbors).not_to receive(:new)
    get_census_navigation path, headers: { 'User-Agent' => 'Googlebot' }
    expect(response).to have_http_status(:ok)
    expect(navigation_links).to eq([nil, nil])
  end
end
