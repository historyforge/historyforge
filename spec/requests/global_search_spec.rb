# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search evidence', type: :request do
  include_context 'Verified visitor'
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers

  it 'distinguishes the enumerated place from the HistoryForge locality and birthplace' do
    set_census_publication(1920, public: true)
    create(:census1920_record, occupation: 'Blacksmith', city: 'Forest Home', county: 'Tompkins',
                               state: 'New York', locality: create(:locality, name: 'Town of Ithaca'),
                               pob: 'Ohio', reviewed_at: Time.current)

    get global_search_path, params: { q: 'blacksmith' }

    result = response.parsed_body.css('.public-hit').sole
    expect(result.text).to include('Forest Home, Tompkins, New York', 'Locality: Town of Ithaca', 'Born in Ohio')
  end

  it 'keeps the same fields when a signed-in visitor gains access to a private schedule' do
    set_census_publication(1920, public: true)
    set_census_publication(1910, public: false, private: true)
    row = create(:census1920_record, first_name: 'Alice', last_name: 'Drake', occupation: 'Teacher',
                                     industry: 'College', street_name: 'Mill', street_house_number: '52',
                                     notes: 'EditorialOnly', reviewed_at: Time.current)
    create(:census1910_record, last_name: 'Drake', occupation: 'Teacher', reviewed_at: Time.current)
    get global_search_path, params: { q: 'Drake teachers', filter: 'census' }
    expect(response).to have_http_status(:ok)
    html = response.parsed_body
    expect(html.css('#public-filter option').map { |o| o['value'] }).not_to include('us_federal_1910')
    result = html.css('.public-hit').sole
    expect(result.text).to include('1920 US Federal Census', 'Drake', '52', 'Mill', 'Teacher', 'College')
    expect(result.text).not_to include('EditorialOnly')
    expect(result.at_css('a')['href']).to eq(census_record_path(**row.census_definition.route_options, id: row.id))
    get global_search_path, params: { q: 'Drake teachers', filter: 'us_federal_1910' }
    expect(response).to have_http_status(:bad_request)

    sign_in create(:administrator)
    get global_search_path(q: 'Drake teachers', filter: 'census')
    expect(response.parsed_body.css('#public-filter option').pluck('value')).to include('us_federal_1910')
    expect(response.parsed_body.css('.public-hit').size).to eq(2)
    expect(response.body).not_to include('EditorialOnly')
    get global_search_path(q: 'EditorialOnly')
    expect(response.parsed_body.css('.public-hit')).to be_empty
  end
end

RSpec.describe 'Public address and photograph results', type: :request do
  include_context 'Verified visitor'

  it 'links historical addresses to the public building without mixing in other addresses' do
    building = create(:building, :reviewed, name: 'Opera House')
    building.addresses.create!(house_number: '35', name: 'Lake', year: 1885)
    create(:building, name: 'Lake Castle')
    get global_search_path, params: { q: 'Lake', filter: 'building' }
    result = response.parsed_body.css('.public-hit').sole
    expect(result.text).to include('35 Lake (as of 1885)', 'Opera House')
    expect(result.at_css('a')['href']).to eq(building_path(building))
  end

  it 'shows a public photograph excerpt and escapes the caption' do
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption: '<b>Winter</b>', description: "#{'Snow ' * 70}Skating at the lake.",
                         notes: 'Secret', reviewed_at: Time.current, created_by: create(:user),
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
    get global_search_path, params: { q: 'skating', filter: 'photograph' }
    result = response.parsed_body.css('.public-hit').sole
    expect(result.text).to include('Skating at the lake', '<b>Winter</b>')
    expect(result.text).not_to include('Secret')
    expect(result.css('b')).to be_empty
    expect(result.at_css('a')['href']).to eq(photograph_path(photo))
  end
end

RSpec.describe 'Public search navigation', type: :request do
  include_context 'Verified visitor'

  def expect_page_number(current, total)
    nav = response.parsed_body.at_css('nav[aria-label="Search results pages"]')
    field = nav.at_css('input[type="number"][name="page"]')
    expect(%w[value min max].map { |key| field[key] }).to eq([current.to_s, '1', total.to_s])
    expect(nav.at_css('#search-page-count').text).to eq("of #{total}")
  end

  it 'continues past page 100 to the actual last result' do
    Person.insert_all!(Array.new(2_001) { |i| { first_name: "Resident#{i}", last_name: 'Hawthorn' } })
    GlobalSearch::Maintenance.new('person').rebuild

    get global_search_path(q: 'Hawthorn', page: 100)
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('2,001 results for “Hawthorn”')
    expect_page_number(100, 101)
    expect(response.parsed_body.css('.public-hit').size).to eq(20)
    get response.parsed_body.at_css('a[rel="next"]')['href']
    expect_page_number(101, 101)
    expect(response.parsed_body.css('.public-hit').sole.text).to include('Resident2000')
    expect(response.parsed_body.at_css('a[rel="next"]')).to be_nil
  end

  it 'omits pagination when the results fit on one page' do
    create(:person, last_name: 'Hawthorn')
    get global_search_path(q: 'Hawthorn')
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('1 result for “Hawthorn”')
    expect(response.parsed_body.css('.public-hit').size).to eq(1)
    expect(response.parsed_body.css('nav[aria-label="Search results pages"]')).to be_empty
  end

  it 'distinguishes no matches from an offset beyond the last match' do
    create(:person, last_name: 'Hawthorn')
    get global_search_path(q: 'Hawthorn', page: 2)
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('1 result for “Hawthorn”')
    expect(response.body).to include('No more results')
    get global_search_path(q: 'Quarry')
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('0 results for “Quarry”')
  end

  it 'keeps the partial name search and filter when following the next link' do
    people = create_list(:person, 21, last_name: 'Hawthorn')
    get global_search_path, params: { q: 'Hawth', filter: 'person' }
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('21 results for “Hawth”')
    link = response.parsed_body.at_css('a[rel="next"]')['href']
    expect(Rack::Utils.parse_query(URI(link).query)).to include('partial' => 'names', 'filter' => 'person')
    get link
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('21 results for “Hawth”')
    expect(response.parsed_body.css('.public-hit a').sole['href']).to eq(person_path(people.last))
  end

  it 'narrows before pagination, keeps search state in links and returns to the first page' do
    create_list(:building, 21, :reviewed, name: 'Marble Hall')
    people = create_list(:person, 21, last_name: 'Marble')
    get global_search_path, params: { q: 'Marble', filter: 'person' }
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('21 results for “Marble”')
    expect_page_number(1, 2)
    links = response.parsed_body.css('.public-hit a').map { |a| a['href'] }
    expect(links).to eq(people.take(20).map { |person| person_path(person) })
    get response.parsed_body.at_css('a[rel="next"]')['href']
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('21 results for “Marble”')
    expect_page_number(2, 2)
    expect(response.parsed_body.css('.public-hit a').sole['href']).to eq(person_path(people.last))
    expect(response.parsed_body.at_css('a[rel="next"]')).to be_nil
    get response.parsed_body.at_css('a[rel="prev"]')['href']
    expect(response.parsed_body.css('.public-hit').size).to eq(20)
  end
end

RSpec.describe 'Public search errors', type: :request do
  include_context 'Verified visitor'

  it 'rejects malformed inputs, unsupported formats and out-of-range pages' do
    [{ q: ['x'] }, { q: 'x', page: '1z' }, { q: 'x', filter: 'address' }, { q: 'x', page: '0' },
     { q: 'x', page: '999999999999999999' },
     { q: '!!!' }, { q: 'Smith', partial: 'all' }].each do |query|
      get global_search_path, params: query
      expect(response).to have_http_status(:bad_request)
      expect(response.body).not_to include('No matching public records')
    end
    get global_search_path(format: :json), params: { q: 'Smith' }
    expect(response).to have_http_status(:not_acceptable)
  end

  it 'distinguishes a timeout from zero hits and retains the query for refinement' do
    allow(GlobalSearch::Search).to receive(:call).and_raise(GlobalSearch::Search::TimedOut)
    get global_search_path, params: { q: 'Smith' }
    expect(response).to have_http_status(:service_unavailable)
    expect(response.parsed_body.at_css('[role="alert"]').text).to include('too long')
    expect(response.parsed_body.at_css('#public-query')['value']).to eq('Smith')
  end
end

RSpec.describe 'Census filter handoff', type: :request do
  include CensusPublicationSettings
  include_context 'Verified visitor'

  before { set_census_publication(1920, public: true) }

  it 'retains the interpretation across pages and shows the actual recorded values' do
    rows = create_list(:census1920_record, 21, year_immigrated: 1894, reviewed_at: Time.current)
    criteria = { q: 'immigrated before 1900', filter: 'us_federal_1920', interpret: 'filters' }
    get global_search_path, params: criteria
    fields = response.parsed_body.css('.public-pagination input[type="hidden"]')
    expect(fields.to_h { |field| [field['name'], field['value']] }).to include(criteria.stringify_keys)
    expect(response.parsed_body.css('.public-hit').size).to eq(20)
    get response.parsed_body.at_css('a[rel="next"]')['href']
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('21 results for “immigrated before 1900”')
    result = response.parsed_body.css('.public-hit').sole
    expect(result.text).to include('Immigration year 1894', rows.last.last_name)
  end

  it 'never exports a mixed keyword search as a looser grid query' do
    create(:census1920_record, last_name: 'Lake', age: 40, reviewed_at: Time.current)
    get global_search_path, params: { q: 'Lake over 30', filter: 'us_federal_1920', interpret: 'filters' }
    expect(response.parsed_body.css('.public-hit').sole.text).to include('Age 40')
    expect(response.body).not_to include('Open census grid', 'Map on the Forge')
  end
end

RSpec.describe 'Public interpretation links', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers

  it 'offers signed-in visitors the People grid only for transferable criteria' do
    sign_in create(:administrator)
    get global_search_path(q: 'people born before 1890', filter: 'person', interpret: 'filters')
    expect(response.parsed_body.at_css('a:contains("Open People grid")')['href']).to eq(
      people_path(results: 1, s: { birth_year_gteq: '1000', birth_year_lt: '1890' })
    )
    set_census_publication(1920, public: true)
    get global_search_path(q: 'Lake over 30', filter: 'us_federal_1920', interpret: 'filters')
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('Open census grid', 'Map on the Forge')
  end

  it 'rechecks schedule visibility and rejects unsupported criteria even for administrators' do
    sign_in create(:administrator)
    set_census_publication(1920, public: true)
    get global_search_path, params: { q: 'teachers', filter: 'us_federal_1920' }
    link = response.parsed_body.at_css('a[href*="interpret=filters"]')['href']
    get link
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Open census grid', 'Map on the Forge')
    get global_search_path, params: { q: 'teachers', filter: 'us_federal_1920', interpret: 'notes_cont' }
    expect(response).to have_http_status(:bad_request)
    set_census_publication(1920, public: false, private: true)
    get link
    expect(response).to have_http_status(:ok)
    set_census_publication(1920, public: false, private: false)
    get link
    expect(response).to have_http_status(:bad_request)
  end
end

RSpec.describe 'Photograph date evidence', type: :request do
  include_context 'Verified visitor'

  def dated_photo(**attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(**attributes, reviewed_at: Time.current, created_by: create(:user),
                                       file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end

  it 'shows the matching years when the original transcription is absent or differs' do
    dated_photo(caption: 'Assessment', date_text: '9154', date_year: '1954')
    dated_photo(caption: 'Market', date_type: 'years', date_year: '1951', date_year_end: '1956')
    dated_photo(caption: 'Parade', date_text: '1954?', date_year: '1954')

    get global_search_path, params: { q: 'photos in 1954', filter: 'photograph', interpret: 'filters' }
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('3 results for “photos in 1954”')
    details = response.parsed_body.css('.public-hit').map { |hit| hit.css('p').text.strip }
    expect(details).to contain_exactly('Indexed under 1954 · Original label “9154”', 'Indexed under 1951–1956', '1954?')
  end
end
