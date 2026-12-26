# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Home search', type: :request do
  def search_people(term)
    get search_people_path, params: { term: }

    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  it 'matches given-name and surname prefixes in both orders before applying the result limit' do
    create_list(:person, 11, last_name: 'Atwater')
    person = Person.create!(first_name: 'Amy', last_name: 'Smith', birth_year: 1882, sex: 'F')
    person.names.create!(first_name: 'Amy', last_name: 'Atwater')

    ['Atwater a', 'Atwater am', 'Atwater amy', 'AmY AtWaTeR'].each do |term|
      results = search_people(term)
      expect(results.pluck('name')).to contain_exactly('Amy Atwater', 'Amy Smith')
      expect(results.pluck('url').uniq.map { |url| URI.parse(url).path }).to eq([person_path(person)])
    end
  end

  it 'matches a literal given-name prefix and exact nickname alternatives' do
    %w[Annette Nancy Nancyann].each do |first_name|
      Person.create!(first_name:, last_name: 'Atwater', sex: 'F')
    end

    expect(search_people('Atwater ANN').pluck('name')).to contain_exactly('Annette Atwater', 'Nancy Atwater')
  end

  it 'suggests the preferred name and unique two-part cross-references' do
    person = create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell')
    create(:person_name, person:, first_name: 'Blanche', middle_name: nil, last_name: 'Stillwell')
    create(:person_name, person:, first_name: 'Blanche', middle_name: 'Irene', last_name: 'Turk')
    create(:person_name, person:, first_name: 'Blanche', middle_name: nil, last_name: 'Turk')

    results = search_people('Turk')

    expect(results.pluck('name')).to contain_exactly('Blanche I Stillwell', 'Blanche Turk')
    expect(results.pluck('url').uniq.map { |url| URI.parse(url).path }).to eq([person_path(person)])
  end

  it 'treats SQL wildcard characters as literal input' do
    create(:person, first_name: 'Amy', last_name: 'Atwater')

    expect(search_people('Atwater a_y')).to be_empty
    expect(search_people('Atwater a%')).to be_empty
    expect(search_people('a_y')).to be_empty
    expect(search_people('a%')).to be_empty
  end

  it 'returns a usable Person URL for a single surname prefix' do
    person = Person.create!(first_name: 'Amy', last_name: 'Adams', sex: 'F')

    result = search_people('Adams').sole
    expect(result.fetch('name')).to eq('Amy Adams')
    expect(URI.parse(result.fetch('url')).path).to eq(person_path(person))
    get result.fetch('url')
    expect(response).to have_http_status(:ok)
  end

  it 'returns usable addresses for readable Buildings' do
    locality = create(:locality, name: 'Town of Caroline')
    address = { name: 'Coddington', prefix: nil, suffix: 'Rd' }
    building = create(:building, :reviewed, locality:, addresses: [
      build(:address, name: 'Quarry', prefix: nil, suffix: 'Rd', house_number: '8', city: 'Ithaca'),
      build(:address, **address, house_number: '10', city: 'Brooktondale', is_primary: false, year: 1900),
      build(:address, name: 'Mill', prefix: nil, suffix: 'St', house_number: '4',
                      city: nil, is_primary: false, year: 1880)
    ])
    create(:building, addresses: [build(:address, **address, house_number: '10')])

    get search_buildings_path, params: { term: '10 Coddington' }

    expect(response).to have_http_status(:ok)
    result = response.parsed_body.sole
    expect(result).to include('id' => building.id)
    expect(result.fetch('name').lines(chomp: true)).to eq([
      '10 Coddington Rd Brooktondale (as of 1900)',
      '4 Mill St Town of Caroline (as of 1880)',
      '8 Quarry Rd Ithaca',
    ])
    expect(URI.parse(result.fetch('url')).path).to eq(building_path(building))
    get result.fetch('url')
    expect(response).to have_http_status(:ok)
  end

  %i[search_people_path search_buildings_path].each do |path|
    it "requires a string term at #{path}" do
      [{ s: { last_name_cont: 'Adams' } }, { term: ['Adams'] }, { term: { name: 'Adams' } }].each do |params|
        get public_send(path), params: params

        expect(response).to have_http_status(:bad_request)
      end
    end

    it "returns no suggestions for a blank term at #{path}" do
      create(:person)
      create(:building, :reviewed)

      get public_send(path), params: { term: " \t " }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end
  end
end
