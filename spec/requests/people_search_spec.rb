# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'People search', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'omits the retired Census index rebuild from the administrator menu' do
    sign_in create(:administrator)
    get people_path

    expect(response).to have_http_status(:ok)
    menu = response.parsed_body.at_css('#admin-menu-item')
    expect(menu).to be_present
    expect(menu.text).not_to include('Rebuild Index')
    expect(menu.at_css('a[href="/census/rebuild"]')).to be_nil
  end

  it 'returns 406 for a search URL with a Markdown extension' do
    expect(PersonSearch).not_to receive(:generate)

    get people_path(format: :md)

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'returns 406 for a People index URL with a JSON extension' do
    get people_path(format: :json)

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'renders the HTML grid when HTML is offered alongside an unsupported format' do
    get people_path, headers: { 'Accept' => 'application/json, text/html' }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('#grid')['data-filters-url'])
      .to eq(advanced_search_filters_people_path(format: :json))
  end

  it 'serves grid metadata without changing saved criteria or columns' do
    post columns_people_path, params: { f: %w[name birth_year] }
    get people_path, params: { s: { names_last_name_eq: 'Smith' } }
    saved = session[:searches].deep_dup

    get advanced_search_filters_people_path(format: :json), params: { s: { names_last_name_eq: 'Jones' } }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('filters')).to include('name', 'names_last_name', 'race')
    expect(session[:searches]).to eq(saved)
  end

  it 'suggests People by alternate name on the extensionless media URL' do
    person = create(:person, first_name: 'Mabel', middle_name: 'M', last_name: 'Smith', birth_year: 1890)
    create(:person_name, person:, first_name: 'Mabel', middle_name: nil, last_name: 'Smith')
    create(:person_name, person:, first_name: 'Mabel', middle_name: 'Marie', last_name: 'Quillford')
    create(:person_name, person:, first_name: 'Mabel', middle_name: nil, last_name: 'Quillford')
    headers = { 'Accept' => 'application/json' }

    get autocomplete_people_path, params: { term: 'Quillford' }, headers: headers

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.sole).to eq(
      'id' => person.id, 'name' => person.name, 'years' => person.years,
      'birth_year' => person.birth_year, 'death_year' => person.death_year,
      'see_names' => ['Mabel M Smith', 'Mabel Quillford'],
      'sex' => person.sex
    )

    get autocomplete_people_path, params: { term: 'No Such Name' }, headers: headers
    expect(response.parsed_body).to eq([])
  end

  it 'limits media autocomplete and checks Person read access' do
    create_list(:person, 11, last_name: 'Quillford')
    get autocomplete_people_path, params: { term: 'Quillford' }
    expect(response.parsed_body.size).to eq(10)

    ability = Ability.new(nil)
    ability.cannot :read, Person
    allow_any_instance_of(People::AutocompleteController).to receive(:current_ability).and_return(ability)
    get autocomplete_people_path, params: { term: 'Quillford' }
    expect(response).to redirect_to(root_path)
  end

  it 'enforces Person read authorization for rows and column changes' do
    ability = Ability.new(nil)
    ability.cannot :read, Person
    allow_any_instance_of(People::GridController).to receive(:current_ability).and_return(ability)

    get grid_people_path(format: :json)
    expect(response).to redirect_to(root_path)

    get advanced_search_filters_people_path(format: :json)
    expect(response).to redirect_to(root_path)

    post columns_people_path, params: { f: %w[name birth_year] }
    expect(response).to redirect_to(root_path)
    expect(session[:searches]).to be_nil
  end

  it 'bounds grid requests to one block and preserves the requested sort across blocks' do
    people = (1800..1902).map { |year| create(:person, birth_year: year) }
    ids = people.reverse.map(&:id)
    sort = { '0' => { colId: 'birth_year', sort: 'desc' } }

    [
      [{}, ids.first(100)],
      [{ to: 2 }, ids.first(2)],
      [{ from: 1, to: 1_000 }, ids.slice(1, 100)],
      [{ from: 100 }, ids.drop(100)],
      [{ from: 100, to: 99 }, []]
    ].each do |range, expected_ids|
      get grid_people_path(format: :json), params: { sort:, **range }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.map { |row| row.dig('name', 'id') }).to eq(expected_ids)
    end
  end

  it 'follows the unfiltered grid order from its person links across pages' do
    youngest = create(:person, birth_year: 1900)
    middle = create(:person, birth_year: 1880)
    oldest = create(:person, birth_year: 1860)

    get grid_people_path(format: :json), params: { from: 1, to: 2, sort: { '0' => { colId: 'birth_year', sort: 'desc' } } }
    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole.fetch('name')
    expect(row.fetch('id')).to eq(middle.id)

    get row.fetch('href')
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    previous = page.at_css('a:has(.fa-chevron-left)')['href']
    following = page.at_css('a:has(.fa-chevron-right)')['href']
    navigation = Rack::Utils.parse_nested_query(URI.parse(row.fetch('href')).query).fetch('navigation')
    expect(previous).to eq(previous_person_path(middle))
    expect(following).to eq(next_person_path(middle))

    get previous, params: { navigation: }
    expect(response).to redirect_to(person_path(youngest, navigation:))
    get following, params: { navigation: }
    expect(response).to redirect_to(person_path(oldest, navigation:))
    follow_redirect!
    page = Nokogiri::HTML(response.body)
    get page.at_css('a:has(.fa-chevron-left)')['href'], params: { navigation: }
    expect(response).to redirect_to(row.fetch('href'))
  end

  it 'finds the same preferred spelling with or without its middle initial and leaves the index alone' do
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell')
    indexed = person.names.sole
    ['Blanche Stillwell', 'Blanche I Stillwell'].each do |term|
      get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: term } }

      expect(response).to have_http_status(:ok)
      row = response.parsed_body.sole
      expect(row.fetch('name')).to include('id' => person.id, 'name' => 'Stillwell, Blanche I')
      expect(row).not_to have_key('see_name')
    end
    expect(person.names.reload.sole).to eq(indexed)
    expect(indexed.reload.searchable_name).to eq('Blanche I Stillwell')
  end

  it 'matches the preferred middle name on a shortened index row without borrowing it for other surnames' do
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell')
    person.names.sole.update!(middle_name: nil)
    person.names.create!(first_name: 'Blanche', middle_name: 'Mary', last_name: 'Turk')
    create(:person, first_name: 'Blanche', middle_name: 'J', last_name: 'Stillwell')

    get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: 'blanche i stillwell' } }
    expect(response.parsed_body.sole.fetch('name')).to include('id' => person.id)

    get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: 'Blanche I Turk' } }
    expect(response.parsed_body).to be_empty

    get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: 'Blanche M Turk' } }
    expect(response.parsed_body.sole.fetch('see_name')).to eq('Stillwell, Blanche I')
  end

  it 'combines a nickname with a middle prefix and treats wildcard characters literally' do
    person = create(:person, first_name: 'William', middle_name: 'Irving', last_name: 'Stillwell')

    get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: 'bill i stillwell' } }
    expect(response.parsed_body.sole.fetch('name')).to include('id' => person.id)

    get grid_people_path(format: :json), params: { s: { name_fuzzy_matches: 'bill _ stillwell' } }
    expect(response.parsed_body).to be_empty
  end

  it 'matches first and last names regardless of capitalization, including alternate names' do
    person = create(:person, first_name: 'Amy', last_name: 'Atwater')
    create(:person_name, person:, first_name: 'Amelia', last_name: 'Smith')
    create(:person, first_name: 'Alice', last_name: 'Robinson')

    [
      { names_last_name_eq: 'atwater' },
      { names_last_name_start: 'aTw' },
      { names_last_name_cont: 'TwAt' },
      { names_first_name_eq: 'AMELIA', names_last_name_eq: 'smith' }
    ].each do |filters|
      get grid_people_path(format: :json), params: { s: filters, from: 0, to: 100 }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.map { |row| row.dig('name', 'id') }).to eq([person.id])
    end
  end

  it 'uses grid name formatting and keeps the search context in links for alternate-name matches' do
    person = create(:person, first_name: 'Amelia', middle_name: 'Jane', last_name: 'Atwater',
                             name_prefix: 'Dr.', name_suffix: 'Jr.')
    create(:person_name, person:, first_name: 'Amy', middle_name: 'Jo', last_name: 'Smith')
    primary_name = 'Atwater Jr, Amelia Jane Dr'

    get grid_people_path(format: :json), params: { s: { names_last_name_eq: 'atwater' }, from: 0, to: 100 }

    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row.fetch('name')).to include('id' => person.id, 'name' => primary_name, 'reviewed' => true)
    expect(row).not_to have_key('see_name')

    filters = { names_last_name_eq: 'smith' }
    get grid_people_path(format: :json), params: { s: filters, from: 0, to: 100 }

    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row.fetch('name')).to eq(
      'id' => person.id,
      'name' => 'Smith, Amy',
      'reviewed' => true,
      'href' => person_path(person, navigation: { s: filters, results: '1' })
    )
    expect(row.fetch('see_name')).to eq(primary_name)
  end

  it 'shows See references only for a different given name or surname' do
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell')
    create(:person_name, person:, first_name: 'Blanche', middle_name: nil, last_name: 'Stillwell')
    create(:person_name, person:, first_name: 'Blanche', middle_name: 'Irene', last_name: 'Turk')
    preferred_name = 'Stillwell, Blanche I'

    get grid_people_path(format: :json), params: { s: { names_last_name_eq: 'Stillwell' } }

    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row.fetch('name')).to include('id' => person.id, 'name' => preferred_name)
    expect(row).not_to have_key('see_name')

    get grid_people_path(format: :json), params: { s: { names_last_name_eq: 'Turk' } }

    expect(response).to have_http_status(:ok)
    row = response.parsed_body.sole
    expect(row.fetch('name')).to include('id' => person.id, 'name' => 'Turk, Blanche')
    expect(row.fetch('see_name')).to eq(preferred_name)
  end

  it 'returns locality short names and ordered census links in the requested columns' do
    locality = create(:locality, name: 'City of Ithaca', short_name: 'Ithaca')
    person = create(:person, localities: [locality])
    first_record = create(:census1910_record, person:, locality:)
    second_record = create(:census1910_record, person:, locality:)
    person_without_records = create(:person)

    get grid_people_path(format: :json), params: { f: %w[name locality_ids census1910], from: 0, to: 100 }

    expect(response).to have_http_status(:ok)
    rows = response.parsed_body.index_by { |row| row.dig('name', 'id') }
    expect(rows.fetch(person.id)).to include(
      'locality_ids' => ['Ithaca'],
      'census1910' => {
        'year' => 1910,
        'id' => [first_record.id, second_record.id],
        'hrefs' => [first_record, second_record].map { |record| census_record_path(year: 1910, id: record.id) }
      }
    )
    expect(rows.fetch(person_without_records.id)).to include('locality_ids' => [])
    expect(rows.fetch(person_without_records.id)).not_to have_key('census1910')
  end

  describe 'filtering by race' do
    let!(:null_race) { create(:person).tap { |person| person.update_column(:race, nil) } }
    let!(:empty_race) { create(:person).tap { |person| person.update_column(:race, '') } }
    let!(:standard_race) { create(:person, race: 'AsiInd') }
    let!(:unknown_race) { create(:person, race: 'unknown') }
    let!(:write_in) { create(:person, race: 'Burmese') }
    let!(:lowercase_write_in) { create(:person, race: 'burmese') }
    let!(:literal_blank) { create(:person, race: 'blank') }

    def matching_people(filters)
      get grid_people_path(format: :json), params: { s: filters, from: 0, to: 100 }

      expect(response).to have_http_status(:ok)
      response.parsed_body.map { |row| row.dig('name', 'id') }
    end

    it 'includes or excludes both null and empty races when Left blank is the only choice' do
      expect(matching_people(race_in: ['blank'])).to contain_exactly(null_race.id, empty_race.id)
      expect(matching_people(race_not_in: ['blank'])).to contain_exactly(
        standard_race.id, unknown_race.id, write_in.id, lowercase_write_in.id, literal_blank.id
      )
    end

    it 'combines Left blank with standard and case-sensitive write-in choices' do
      expect(matching_people(race_in: %w[blank AsiInd Burmese])).to contain_exactly(
        null_race.id, empty_race.id, standard_race.id, write_in.id
      )
      expect(matching_people(race_not_in: %w[blank AsiInd Burmese])).to contain_exactly(
        unknown_race.id, lowercase_write_in.id, literal_blank.id
      )
    end

    it 'combines Left blank and Other for inclusion and exclusion' do
      choices = ['blank', RaceWriteInFilter::RACE_WRITE_IN_FILTER]

      expect(matching_people(race_in: choices)).to contain_exactly(
        null_race.id, empty_race.id, write_in.id, lowercase_write_in.id, literal_blank.id
      )
      expect(matching_people(race_not_in: choices)).to contain_exactly(standard_race.id, unknown_race.id)
    end
  end

  it 'sorts by surname before given name and follows that order in record navigation' do
    longer = create(:person, first_name: 'Abram', last_name: 'Brownell')
    later = create(:person, first_name: 'Haines', last_name: 'Brown')
    earlier = create(:person, first_name: 'Jenny', last_name: 'Zimmer')
    alternate = create(:person_name, person: earlier, first_name: 'Abby', last_name: 'Brown')
    create(:person, first_name: 'Alice', last_name: 'Brower')

    # Reproduce the order of the old combined sort keys regardless of the test database collation.
    longer.names.first.update_columns(sortable_name: '1')
    later.names.first.update_columns(sortable_name: '2')
    alternate.update_columns(sortable_name: '3')

    filters = { s: { names_last_name_start: 'brown' } }
    get grid_people_path(format: :json), params: filters.merge(from: 0, to: 100)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.map { |row| row.dig('name', 'id') }).to eq([earlier.id, later.id, longer.id])
    expect(response.parsed_body.map { |row| row.dig('name', 'name') }).to eq([
      'Brown, Abby',
      'Brown, Haines',
      'Brownell, Abram'
    ])
    expect(response.parsed_body.map { |row| row['see_name'] }).to eq(['Zimmer, Jenny', nil, nil])

    descending = filters.merge(sort: { '0' => { colId: 'name', sort: 'desc' } })
    get grid_people_path(format: :json), params: descending.merge(from: 0, to: 100)
    expect(response).to have_http_status(:ok)
    rows = response.parsed_body.map { |row| row.fetch('name') }
    expect(rows.pluck('id')).to eq([longer.id, later.id, earlier.id])

    detail_path = rows.second.fetch('href')
    navigation = Rack::Utils.parse_nested_query(URI.parse(detail_path).query).fetch('navigation')
    get detail_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    get page.at_css('a:has(.fa-chevron-left)')['href'], params: { navigation: }
    expect(response).to redirect_to(rows.first.fetch('href'))
    get page.at_css('a:has(.fa-chevron-right)')['href'], params: { navigation: }
    expect(response).to redirect_to(rows.last.fetch('href'))

    get people_path, params: descending
    expect(response).to have_http_status(:ok)
    get person_path(later)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    navigation = descending.merge(results: '1')
    get page.at_css('a:has(.fa-chevron-left)')['href']
    expect(response).to redirect_to(person_path(longer, navigation:))
    get page.at_css('a:has(.fa-chevron-right)')['href']
    expect(response).to redirect_to(person_path(earlier, navigation:))
  end
end
