# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'People name navigation', :unverified, type: :request do
  include_context 'Verified visitor'

  it 'seeks in both directions by case-insensitive name, missing middle name and ID, wrapping at either end' do
    last = create(:person, last_name: 'Smith', first_name: 'Anne', middle_name: 'Beth')
    first = create(:person, last_name: 'Smith', first_name: 'Anne', middle_name: nil)
    second = create(:person, last_name: 'smith', first_name: 'ANNE', middle_name: '')
    queries = []
    capture = ->(*args) do
      payload = args.last
      queries << payload[:sql] if payload[:name] == 'Search navigation'
    end

    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      get next_person_path(first)
      expect(response).to redirect_to(person_path(second))
      get previous_person_path(last)
      expect(response).to redirect_to(person_path(second))
      get previous_person_path(first)
      expect(response).to redirect_to(person_path(last))
      get next_person_path(last)
      expect(response).to redirect_to(person_path(first))
    end

    expect(queries.size).to eq(4)
    expect(queries).to match([include(') > ROW('), include(') < ROW('), include(') < ROW('), include(') > ROW(')])
  end

  it 'honors a remembered search but lets an explicit ascending name sort use the full list' do
    first = create(:person, first_name: 'Anne', last_name: 'Smith')
    middle = create(:person, first_name: 'Bob', last_name: 'Smith')
    last = create(:person, first_name: 'Anne', last_name: 'Taylor')
    criteria = { s: { names_first_name_eq: 'Anne' } }
    get people_path(**criteria)
    get next_person_path(first)
    expect(response).to redirect_to(person_path(last, navigation: criteria.merge(results: '1')))

    navigation = { results: '1', sort: { '0' => { colId: 'name', sort: 'asc' } } }
    get next_person_path(first, navigation:)
    expect(response).to redirect_to(person_path(middle, navigation:))
  end

  it 'wraps to the same person when the default list has one record' do
    person = create(:person)
    get previous_person_path(person)
    expect(response).to redirect_to(person_path(person))
    get next_person_path(person)
    expect(response).to redirect_to(person_path(person))
  end

  it 'keeps the session locality on a bare link' do
    locality = create(:locality)
    first = create(:person, last_name: 'Alpha', localities: [locality])
    create(:person, last_name: 'Bravo')
    last = create(:person, last_name: 'Charlie', localities: [locality])
    get person_path(first, locality_slug: locality.slug)
    get next_person_path(first)
    expect(response).to redirect_to(person_path(last))
  end

  it 'preserves a custom sort without filters' do
    first = create(:person, last_name: 'Alpha')
    create(:person, last_name: 'Bravo')
    last = create(:person, last_name: 'Charlie')
    navigation = { results: '1', sort: { '0' => { colId: 'name', sort: 'desc' } } }
    get next_person_path(first, navigation:)
    expect(response).to redirect_to(person_path(last, navigation:))
  end
end
