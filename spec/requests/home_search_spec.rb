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

  it 'treats SQL wildcard characters as literal input' do
    create(:person, first_name: 'Amy', last_name: 'Atwater')

    expect(search_people('Atwater a_y')).to be_empty
    expect(search_people('Atwater a%')).to be_empty
  end
end
