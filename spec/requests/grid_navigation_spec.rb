# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Search result navigation', :unverified, type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings
  include_context 'Verified visitor'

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

  # A browser forwards the record URL's explicit criteria on shared pages.
  def expect_navigation_redirect(link, destination, navigation: nil)
    get link, params: (navigation ? { navigation: } : {})
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(destination)
  end

  def expect_shared_locality_next(guest, rows)
    href = rows.first.fetch('href')
    navigation = Rack::Utils.parse_nested_query(URI.parse(href).query).fetch('navigation')
    guest.get href
    expect(guest.response).to have_http_status(:ok)
    following = guest.response.parsed_body.at_css('a:has(.fa-chevron-right)')['href']
    guest.get following, params: { navigation: }
    expect(guest.response).to have_http_status(:see_other)
    expect(URI.parse(guest.response.location).request_uri).to eq(rows.last.fetch('href'))
  end

  it 'follows the unfiltered Buildings grid in the selected sort order' do
    earlier = create(:building, :reviewed, name: 'Alpha')
    middle = create(:building, :reviewed, name: 'Bravo')
    later = create(:building, :reviewed, name: 'Charlie')
    create(:building, name: 'Delta')

    get grid_buildings_path(format: :json), params: { from: 1, to: 2, sort: { '0' => { colId: 'name', sort: 'desc' } } }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole.fetch('street_address')
    expect(row.fetch('id')).to eq(middle.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    expect(navigation_paths).to eq([previous_building_path(middle), next_building_path(middle)])
    context = Rack::Utils.parse_nested_query(URI.parse(row.fetch('href')).query).fetch('navigation')
    expect_navigation_redirect(following, building_path(earlier, navigation: context), navigation: context)
    expect_navigation_redirect(previous, building_path(later, navigation: context), navigation: context)
    follow_redirect!
    expect_navigation_redirect(navigation_links.first, building_path(earlier, navigation: context), navigation: context)
    expect(flash[:notice]).to be_nil
    follow_redirect!
    expect_navigation_redirect(navigation_links.last, building_path(later, navigation: context), navigation: context)
  end

  it 'skips unreadable neighbors when a signed-in reader navigates between buildings' do
    earlier = create(:building, :reviewed, name: 'Alpha')
    create(:building, name: 'Bravo')
    later = create(:building, :reviewed, name: 'Charlie')
    sign_in create(:active_user)

    get grid_buildings_path(format: :json), params: { from: 0, to: 1, sort: { '0' => { colId: 'name', sort: 'asc' } } }
    row = response.parsed_body.sole.fetch('street_address')
    expect(row.fetch('id')).to eq(earlier.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    following = navigation_links.last
    context = Rack::Utils.parse_nested_query(URI.parse(following).query).fetch('navigation')
    expect_navigation_redirect(following, building_path(later, navigation: context))
  end

  it 'uses the Buildings index preference key for signed-in navigation and bare return' do
    first = create(:building, :reviewed, name: 'Depot Alpha')
    second = create(:building, :reviewed, name: 'Depot Bravo')
    create(:building, :reviewed, name: 'Market')
    user = create(:active_user)
    sign_in user
    criteria = { s: { name_start: 'Depot' }, sort: { '0' => { colId: 'name', sort: 'asc' } } }
    get buildings_path(**criteria)
    expect(response).to have_http_status(:ok)
    expect(user.search_params.find_by!(model: 'Buildings::MainController').params).to eq(criteria.deep_stringify_keys)

    expect_navigation_redirect(next_building_path(first), building_path(second, navigation: criteria.merge(results: '1')))
    expect_navigation_redirect(return_to_search_building_path(second), buildings_path)
    follow_redirect!
    expect(response).to redirect_to(buildings_path(**criteria))

    navigation = { results: '1' }
    expect_navigation_redirect(return_to_search_building_path(second, navigation:), buildings_path(**navigation))
  end

  it 'rejects crawlers on all Buildings navigation routes before loading a record' do
    expect(Building).not_to receive(:find)
    expect(ExtractNavigationParams).not_to receive(:call)

    [previous_building_path(1), next_building_path(1), return_to_search_building_path(1)].each do |path|
      get path, headers: { 'User-Agent' => 'Googlebot' }
      expect(response).to have_http_status(:not_found)
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    end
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
      expect_navigation_redirect(navigation_links.last, building_path(bravo, navigation:), navigation:)
      follow_redirect!
      expect_navigation_redirect(navigation_links.first, building_path(alpha, navigation:), navigation:)
    end
  end

  it 'keeps building navigation within the nearby search limit' do
    buildings = create_list(:building, 6, :reviewed, lat: -42.50002, lon: 71.20002)
    navigation = { results: '1', near: '-42.5+71.2', sort: { '0' => { colId: 'id', sort: 'asc' } } }

    get building_path(buildings[4], navigation:)
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    expect_navigation_redirect(previous, building_path(buildings[3], navigation:), navigation:)
    expect_navigation_redirect(following, building_path(buildings[0], navigation:), navigation:)
    expect(flash[:notice]).to be_nil
    follow_redirect!
    expect_navigation_redirect(navigation_links.first, building_path(buildings[4], navigation:), navigation:)

    get next_building_path(buildings[5], navigation:)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(buildings_path(**navigation))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('5 matching records')
    address = buildings[5].primary_street_address.squish
    expect(response.parsed_body.at_css('#alerts .alert-text').text)
      .to eq("You searched for nearby buildings. #{address} isn’t in those results.")

    criteria = navigation.except(:results)
    get buildings_path(**criteria)
    expect(response).to have_http_status(:ok)
    expect_navigation_redirect(next_building_path(buildings[4]), building_path(buildings[0], navigation:))
    expect_navigation_redirect(return_to_search_building_path(buildings[4]), buildings_path)
    follow_redirect!
    expect(response).to redirect_to(buildings_path(**criteria))
    follow_redirect!
    expect(response).to have_http_status(:ok)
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
    expect_navigation_redirect(navigation_links.last, building_path(last, navigation:), navigation:)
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
      previous, following = navigation_links
      expect_navigation_redirect(previous, person_path(duplicate, navigation:), navigation:)
      expect_navigation_redirect(following, person_path(last, navigation:), navigation:)
      follow_redirect!
      expect_navigation_redirect(navigation_links.first, person_path(middle, navigation:), navigation:)
    end
  end

  it 'uses explicit person criteria ahead of the saved criteria for the same reader' do
    first = create(:person, first_name: 'Adam', last_name: 'Smith')
    second = create(:person, first_name: 'Bob', last_name: 'Smith')
    create(:person, first_name: 'Carol', last_name: 'Jones')
    user = create(:active_user)
    sign_in user

    sort = { '0' => { colId: 'name', sort: 'asc' } }
    saved = { s: { names_last_name_eq: 'Jones' }, sort: }
    get people_path(**saved)
    expect(response).to have_http_status(:ok)
    preference = user.search_params.find_by!(model: 'People::MainController')
    expect(preference.params).to eq(saved.deep_stringify_keys)
    navigation = { results: '1', s: { names_last_name_eq: 'Smith' }, sort: }
    get people_path(**navigation)
    expect(response).to have_http_status(:ok)
    get response.parsed_body.at_css('#grid')['data-results-url'], params: { from: 0, to: 2 }
    expect(response).to have_http_status(:ok)
    rows = response.parsed_body.map { |row| row.fetch('name') }
    expect(rows.pluck('id')).to eq([first.id, second.id])
    expect(preference.reload.params).to eq(saved.deep_stringify_keys)

    get rows.first.fetch('href')
    expect_navigation_redirect(navigation_links.last, rows.last.fetch('href'))
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.headers['X-Robots-Tag']).to include('noindex')

    follow_redirect!
    following = navigation_links.last
    get people_path(s: { names_last_name_eq: 'Another search' }, sort:)
    expect(response).to have_http_status(:ok)
    expect_navigation_redirect(following, person_path(first, navigation:))
    follow_redirect!
    expect_navigation_redirect(navigation_links.first, person_path(second, navigation:))
  end

  it 'uses the full People list for an explicit unfiltered link and restores a bare return' do
    smith = create(:person, last_name: 'Smith')
    jones = create(:person, last_name: 'Jones')
    criteria = { s: { names_last_name_eq: 'Smith' } }
    navigation = { results: '1' }
    get people_path(**criteria)

    expect_navigation_redirect(next_person_path(smith, navigation:), person_path(jones, navigation:))
    expect_navigation_redirect(return_to_search_person_path(jones, navigation:), people_path(**navigation))
    expect_navigation_redirect(return_to_search_person_path(jones), people_path)
    follow_redirect!
    expect(response).to redirect_to(people_path(**criteria))
  end

  it 'authorizes the Person before looking up neighbors' do
    person = create(:person)
    ability = Ability.new(nil)
    ability.cannot :read, Person
    allow_any_instance_of(People::NavigationController).to receive(:current_ability).and_return(ability)
    expect(SearchNavigationNeighbors).not_to receive(:new)

    get next_person_path(person)
    expect(response).to redirect_to(root_path)
  end

  it 'rejects crawlers on all People navigation routes before finding the record' do
    expect(Person).not_to receive(:find)

    [previous_person_path(1), next_person_path(1), return_to_search_person_path(1)].each do |path|
      get path, headers: { 'User-Agent' => 'PeRpLeXiTy/1.0' }

      expect(response).to have_http_status(:not_found)
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    end
  end

  it 'keeps navigation on the current record when it is the only result' do
    person = create(:person, last_name: 'Smith')
    create(:person, last_name: 'Jones')
    navigation = { results: '1', s: { names_last_name_eq: 'Smith' } }

    expect_navigation_redirect(previous_person_path(person, navigation:), person_path(person, navigation:))
    expect(flash[:notice]).to be_nil
    expect_navigation_redirect(next_person_path(person, navigation:), person_path(person, navigation:))
    expect(flash[:notice]).to be_nil
  end

  it 'explains why a bare Person link returns to the remembered search' do
    create(:person, last_name: 'Smith')
    outside = create(:person, first_name: 'Mary', last_name: 'Jones')
    criteria = { s: { names_last_name_eq: 'Smith' } }
    get people_path(**criteria)

    get person_path(outside)
    expect(response.parsed_body.at_css('#alerts').text).to be_blank
    get navigation_links.last
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(people_path(**criteria, results: '1'))
    follow_redirect!

    expect(response.parsed_body.at_css('#alerts .alert-text').text)
      .to eq('You searched for people with the last name Smith. Mary Jones isn’t in those results.')
  end

  it 'preserves saved person criteria when redirecting to the next detail' do
    first = create(:person, first_name: 'Adam', last_name: 'Smith')
    second = create(:person, first_name: 'Bob', last_name: 'Smith')
    user = create(:active_user)
    sign_in user

    saved = { s: { names_last_name_eq: 'Smith' }, sort: { '0' => { colId: 'name', sort: 'asc' } } }
    user.search_params.create!(model: 'People::MainController', params: saved)

    get person_path(first)
    expect_navigation_redirect(navigation_links.last, person_path(second, navigation: saved.merge(results: '1')))
  end

  it 'checks whether the reader can access the building before looking up neighbors' do
    building = create(:building)
    sign_in create(:active_user)
    expect(SearchNavigationNeighbors).not_to receive(:new)

    get next_building_path(building, navigation: { results: '1' })
    expect(response).to redirect_to(root_path)
  end

  it 'navigates the default People and Buildings lists from direct record links' do
    people = create_list(:person, 2)
    buildings = create_list(:building, 2, :reviewed)
    create(:building)

    [people, buildings].each do |first, other|
      get polymorphic_path(first)
      previous, following = navigation_links
      expect_navigation_redirect(following, polymorphic_path(other))
      expect_navigation_redirect(previous, polymorphic_path(other))
      expect(flash[:notice]).to be_nil
    end
  end

  it 'looks up neighbors only after a human reader follows a directional link' do
    navigation = { results: '1', sort: { '0' => { colId: 'id', sort: 'asc' } } }
    records = [create(:person), create(:building, :reviewed)]
    expect(SearchNavigationNeighbors).not_to receive(:new)
    expect(ExtractNavigationParams).not_to receive(:call)
    records.each do |record|
      get polymorphic_path(record)
      expect(navigation_links).to all(be_present)
      get polymorphic_path(record, navigation:)
      expect(navigation_links).to all(be_present)
      links = Nokogiri::HTML(response.body).css('a[rel~="prev"], a[rel~="next"]')
      expect(links.map { |link| link['rel'] }).to eq(['prev nofollow', 'next nofollow'])
      expect(links.map { |link| link['data-turbo-prefetch'] }).to eq(%w[false false])
      previous = navigation_links.first

      headers = { 'User-Agent' => 'Googlebot' }
      get polymorphic_path(record, navigation:), headers: headers
      expect(response).to have_http_status(:ok)
      expect(navigation_links).to all(be_present)
      get previous, headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'uses a remembered sort even when the visitor has no saved filters' do
    earlier = create(:building, :reviewed, name: 'Alpha')
    later = create(:building, :reviewed, name: 'Bravo')
    sort = { '0' => { colId: 'name', sort: 'desc' } }
    get buildings_path(sort:)
    expect(response).to have_http_status(:ok)

    expect_navigation_redirect(return_to_search_building_path(later), buildings_path)
    follow_redirect!
    expect(response).to redirect_to(buildings_path(sort:))
    expect_navigation_redirect(next_building_path(later), building_path(earlier, navigation: { results: '1', sort: }))
  end

  it 'checks Census schedule visibility before loading a navigation record' do
    set_census_publication(1910, public: false)
    expect(Census1910Record).not_to receive(:find)
    expect(CensusRecordSearch).not_to receive(:generate)

    get next_census_record_path(year: 1910, id: 1)
    expect(response).to redirect_to(root_path)
  end

  it 'rejects crawlers on Census navigation routes before record lookup' do
    expect(Census1910Record).not_to receive(:find)
    routes = [
      previous_census_record_path(year: 1910, id: 1),
      next_census_record_path(year: 1910, id: 1),
      return_to_search_census_record_path(year: 1910, id: 1)
    ]

    routes.each do |path|
      get path, headers: { 'User-Agent' => 'BingPreview/1.0' }
      expect(response).to have_http_status(:not_found)
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    end
  end

  it 'keeps Census filters, scope, and sorting when moving between records' do
    verify_visitor
    reviewed_at = 1.day.ago
    youngest = create(:census1910_record, reviewed_at:, age: 20, last_name: 'Brown')
    middle = create(:census1910_record, reviewed_at:, age: 30, last_name: 'Brown')
    oldest = create(:census1910_record, reviewed_at:, age: 40, last_name: 'Brown')
    create(:census1910_record, reviewed_at:, age: 35, last_name: 'Brown', building: create(:building, :reviewed))
    create(:census1910_record, reviewed_at:, age: 35, last_name: 'Jones')

    get grid_census_records_path(year: 1910, format: :json), params: {
      from: 1, to: 2, scope: 'unhoused', s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'age', sort: 'desc' } },
    }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole.fetch('name')
    expect(row.fetch('id')).to eq(middle.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    previous, following = navigation_links
    paths = [
      previous_census_record_path(year: 1910, id: middle.id),
      next_census_record_path(year: 1910, id: middle.id)
    ]
    expect(navigation_links).to eq(paths)
    context = Rack::Utils.parse_nested_query(URI.parse(row.fetch('href')).query).fetch('navigation')
    expect_navigation_redirect(previous, census_record_path(year: 1910, id: oldest.id, navigation: context),
                               navigation: context)
    expect_navigation_redirect(following, census_record_path(year: 1910, id: youngest.id, navigation: context),
                               navigation: context)
    get URI.parse(response.location).request_uri
    expect_navigation_redirect(navigation_links.first, row.fetch('href'), navigation: context)

    get census_record_path(year: 1910, id: youngest.id, navigation: context)
    expect_navigation_redirect(navigation_links.last, census_record_path(year: 1910, id: oldest.id, navigation: context),
                               navigation: context)
    expect(flash[:notice]).to be_nil
    get URI.parse(response.location).request_uri
    expect_navigation_redirect(navigation_links.first, census_record_path(year: 1910, id: youngest.id, navigation: context),
                               navigation: context)
  end

  it 'skips unreviewed Census neighbors for a signed-in reader' do
    first = create(:census1910_record, reviewed_at: 1.day.ago, last_name: 'Brown')
    create(:census1910_record, reviewed_at: nil, last_name: 'Brown')
    last = create(:census1910_record, reviewed_at: 1.day.ago, last_name: 'Brown')
    sign_in create(:active_user)

    navigation = { results: '1', s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    get census_record_path(year: 1910, id: first.id, navigation:)
    expect_navigation_redirect(navigation_links.last, census_record_path(year: 1910, id: last.id, navigation:))
  end

  it 'keeps an explicit Census locality when a guest opens a shared grid result in a fresh session' do
    verify_visitor
    locality = create(:locality)
    other_locality = create(:locality)
    reviewed_at = Time.current
    first = create(:census1910_record, locality:, reviewed_at:, last_name: 'Brown')
    elsewhere = create(:census1910_record, locality: other_locality, reviewed_at:, last_name: 'Brown')
    last = create(:census1910_record, locality:, reviewed_at:, last_name: 'Brown')
    criteria = { locality_slug: locality.slug, s: { last_name_eq: 'Brown' },
                 sort: { '0' => { colId: 'id', sort: 'asc' } } }
    grid_path = grid_census_records_path(year: 1910, format: :json)
    get grid_path, params: criteria.merge(from: 0, to: 10)
    expect(response).to have_http_status(:ok)
    rows = response.parsed_body.map { |row| row.fetch('name') }
    expect(rows.pluck('id')).to eq([first.id, last.id])

    guest = open_session
    expect_shared_locality_next(guest, rows)
    verify_visitor(guest)
    guest.get grid_path, params: criteria.merge(locality_slug: other_locality.slug)
    expect(guest.response.parsed_body.map { |row| row.fetch('name').fetch('id') }).to eq([elsewhere.id])
    expect_shared_locality_next(guest, rows)
    guest.get grid_path, params: criteria.except(:locality_slug)
    expect(guest.response.parsed_body.map { |row| row.fetch('name').fetch('id') }).to eq([elsewhere.id])

    get grid_path, params: criteria.merge(locality_slug: other_locality.slug, s: { locality_id_in: [locality.id] })
    filtered = response.parsed_body.map { |row| row.fetch('name') }
    expect(filtered.pluck('id')).to eq([first.id, last.id])
    expect_shared_locality_next(guest, filtered)
  end

  it 'keeps explicitly selected localities on shared People and Buildings grid links' do
    locality = create(:locality)
    other_locality = create(:locality)
    first_person = create(:person, last_name: 'Alpha', localities: [locality])
    create(:person, last_name: 'Bravo', localities: [other_locality])
    last_person = create(:person, last_name: 'Charlie', localities: [locality])
    first_building = create(:building, :reviewed, name: 'Alpha', locality:)
    create(:building, :reviewed, name: 'Bravo', locality: other_locality)
    last_building = create(:building, :reviewed, name: 'Charlie', locality:)
    grids = [
      [grid_people_path(format: :json), 'name', [first_person.id, last_person.id]],
      [grid_buildings_path(format: :json), 'street_address', [first_building.id, last_building.id]]
    ]

    grids.each do |path, column, ids|
      get path, params: { locality_slug: locality.slug, sort: { '0' => { colId: 'name', sort: 'asc' } } }
      expect(response).to have_http_status(:ok)
      rows = response.parsed_body.map { |row| row.fetch(column) }
      expect(rows.pluck('id')).to eq(ids)
      expect_shared_locality_next(open_session, rows)
    end
  end

  it 'explains a Census search on the grid and escapes the filter value' do
    verify_visitor
    record = create(:census1910_record, reviewed_at: Time.current)
    surname = 'Smith <em>family</em>'
    navigation = { results: '1', s: { last_name_eq: surname } }

    get previous_census_record_path(year: 1910, id: record.id, navigation:)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(census_search_path(year: 1910, **navigation))
    follow_redirect!

    notice = response.parsed_body.at_css('#alerts .alert-text')
    expect(notice.text).to eq("You searched the 1910 US Federal Census for the last name #{surname}. " \
                              "#{record.name} isn’t in those results.")
    expect(notice.at_css('em')).to be_nil
  end

  it 'uses portable PostgreSQL syntax for Census sheet navigation' do
    sheet = { reviewed_at: 1.day.ago, enum_dist: '171', page_number: 8, page_side: 'A' }
    _first, middle, last = create_list(:census1920_record, 3, **sheet)
    create(:census1920_record, **sheet.merge(page_side: 'B'))
    navigation = { results: '1', s: { enum_dist_eq: '171', page_number_eq: '8', page_side_eq: 'A' } }
    queries = []
    capture = ->(*args) do
      payload = args.last
      queries << payload[:sql] if payload[:name] == 'Search navigation'
    end

    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      get census_record_path(year: 1920, id: middle.id, navigation:)
      expect(response).to have_http_status(:ok)
      expect(queries).to be_empty
      expect_navigation_redirect(navigation_links.last, census_record_path(year: 1920, id: last.id, navigation:), navigation:)
    end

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
    get grid_census_records_path(year: 1910, format: :json), params: search.merge(from: 1, to: 2)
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
    previous, following = navigation_links
    navigation = Rack::Utils.parse_nested_query(URI.parse(show_path).query).fetch('navigation')
    expect_navigation_redirect(previous, census_record_path(year: 1910, id: oldest.id, navigation:))
    expect_navigation_redirect(following, census_record_path(year: 1910, id: youngest.id, navigation:))

    patch retry_form['action'], params: { census_record: { last_name: 'Jones' } }
    expect(response).to redirect_to(show_path)
    follow_redirect!
    following = navigation_links.last
    return_link = Nokogiri::HTML(response.body).at_css('nav[aria-label="Record navigation"] a[rel="nofollow"]')['href']
    expect_navigation_redirect(return_link, census_search_path(year: 1910, **navigation.symbolize_keys))
    get following
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(census_search_path(year: 1910, **navigation.symbolize_keys))
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts .alert-text').text)
      .to eq("#{middle.reload.name} isn’t in the results for the filters shown below.")
  end

  it 'follows mixed Census sorting across blank values and tied rows' do
    verify_visitor
    reviewed_at = 1.day.ago
    older = create(:census1910_record, reviewed_at:, age: 40, last_name: 'Brown')
    tied = create_list(:census1910_record, 2, reviewed_at:, age: 30, last_name: 'Brown')
    same_age = create(:census1910_record, reviewed_at:, age: 30, last_name: 'Jones')
    missing_age = create(:census1910_record, reviewed_at:, age: nil, last_name: 'Jones')
    create(:census1910_record, reviewed_at: nil, age: nil, last_name: 'Brown')
    sort = { '0' => { colId: 'age', sort: 'desc' }, '1' => { colId: 'last_name', sort: 'asc' } }

    get grid_census_records_path(year: 1910, format: :json), params: { from: 0, to: 10, sort: }
    rows = response.parsed_body.map { |row| row.fetch('name') }
    expect(rows.pluck('id')).to eq([missing_age, older, *tied, same_age].map(&:id))

    rows.each_with_index do |row, index|
      get row.fetch('href')
      expect(response).to have_http_status(:ok)
      previous, following = navigation_links
      navigation = Rack::Utils.parse_nested_query(URI.parse(row.fetch('href')).query).fetch('navigation')
      expect_navigation_redirect(previous, rows[index - 1].fetch('href'), navigation:) if index.positive?
      expect_navigation_redirect(following, rows[index + 1].fetch('href'), navigation:) if index + 1 < rows.size
    end
  end

  it 'serves a crawled Census record without looking up neighbors' do
    reviewed_at = 1.day.ago
    first = create(:census1910_record, reviewed_at:, last_name: 'Brown')
    navigation = { results: '1', s: { last_name_eq: 'Brown' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    path = census_record_path(year: 1910, id: first.id, navigation:)

    expect(SearchNavigationNeighbors).not_to receive(:new)
    get path
    previous = previous_census_record_path(year: 1910, id: first.id)
    following = next_census_record_path(year: 1910, id: first.id)
    expect(navigation_links).to eq([previous, following])

    headers = { 'User-Agent' => 'Googlebot' }
    get path, headers: headers
    expect(response).to have_http_status(:ok)
    expect(navigation_links).to eq([previous, following])
    get following, headers: headers
    expect(response).to have_http_status(:not_found)
  end
end
