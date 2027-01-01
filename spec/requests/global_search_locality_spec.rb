# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Global search within a locality', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers
  include_context 'Verified visitor'

  let(:locality) { create(:locality, name: 'Lansing') }
  let(:other) { create(:locality, name: 'Ithaca') }

  before do
    set_census_publication(1920, public: true)
    put set_locality_path(locality), params: { return_to: global_search_path }
  end

  def results(query, **options)
    get global_search_path(q: query, **options)
    expect(response).to have_http_status(:ok)
    response.parsed_body.css('.public-hit h2 a').map { |a| a['href'] }
  end

  it 'scopes aliases, historic addresses and census appearances before ranking and paging' do
    create_list(:person, 21, last_name: 'Hawthorn', localities: [other])
    person = create(:person, localities: [locality, other])
    person.names.create!(first_name: 'Ada', last_name: 'Hawthorn')
    building = create(:building, :reviewed, locality:)
    building.addresses.create!(house_number: '15', name: 'Hawthorn', year: 1885)
    create(:building, :reviewed, name: 'Hawthorn', locality: other)
    resident = create(:person, last_name: 'Hawthorn')
    row = create(:census1920_record, person: resident, last_name: 'Hawthorn', locality:, reviewed_at: Time.current)
    create(:census1920_record, last_name: 'Hawthorn', locality: other, reviewed_at: Time.current)
    people = [person_path(person), person_path(resident)]
    expect(results('Hawthorn')).to match_array([*people, building_path(building), polymorphic_path(row)])
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('4 results for “Hawthorn”')
    expect(response.body).not_to include('Search all localities')
    expect(results('Hawth', filter: 'person', partial: 'names')).to match_array(people)
  end

  it 'limits suggested spellings to local evidence and offers expansion only on a first-page miss' do
    create(:person, last_name: 'Drake', localities: [other])
    expect(results('Drkae', filter: 'person')).to be_empty
    expect(response.body).not_to include('Did you mean')
    expect(response.body).to include('Search all localities')
    expect(results('Drake', filter: 'person', page: 2)).to be_empty
    expect(response.body).not_to include('Search all localities')
  end

  it 'scopes structured searches even without residual keywords' do
    person = create(:person, birth_year: 1880, localities: [locality])
    create(:person, birth_year: 1870, localities: [other])
    row = create(:census1920_record, locality:, year_immigrated: 1890, reviewed_at: Time.current)
    create(:census1920_record, locality: other, year_immigrated: 1890, reviewed_at: Time.current)
    expect(results('people born before 1890', filter: 'person', interpret: 'filters')).to eq([person_path(person)])
    expect(results('immigrated before 1900', filter: 'us_federal_1920', interpret: 'filters')).to eq([polymorphic_path(row)])
  end

  it 'uses readable person and building links for photographs, without duplicates' do
    person = create(:person, localities: [locality])
    building = create(:building, :reviewed, locality:)
    linked = photo(people: [person], buildings: [building])
    house = photo(buildings: [building])
    portrait = photo(people: [person])
    draft_link = photo(buildings: [create(:building, locality:)])
    photo(people: [create(:person, localities: [other])])
    photo
    expected = [linked, house, portrait].map { |record| photograph_path(record) }
    expect(results('Market', filter: 'photograph')).to match_array(expected)
    expect(results('photos in 1954', filter: 'photograph', interpret: 'filters')).to match_array(expected)
    sign_in create(:administrator)
    expect(results('Market', filter: 'photograph')).to match_array(expected + [photograph_path(draft_link)])
  end

  it 'keeps explicit partial-name and structured criteria when expanding a search' do
    [{ q: 'Hawth', filter: 'person', partial: 'names' },
     { q: 'buildings built before 1900', filter: 'building', interpret: 'filters' }].each do |query|
      get global_search_path(**query)
      button = response.parsed_body.at_css('button:contains("Search all localities")')
      expect(button.parent['action']).to eq(reset_localities_path)
      expect(button.parent.at_css('input[name="return_to"]')['value']).to eq(global_search_path(**query))
    end
  end

  def photo(**links)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption: 'Market', date_year: '1954', reviewed_at: Time.current, created_by: create(:user),
                         file: { io: file, filename: 'market.png', content_type: 'image/png' }, **links)
    end
  end
end
