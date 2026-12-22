# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Record detail routes', type: :routing do
  it 'uses the People detail controller without shadowing grid and edit routes' do
    expect(get: '/people/27').to route_to('people/details#show', id: '27')
    expect(get: '/people/new').to route_to('people/main#new')
    expect(get: '/people/autocomplete').to route_to('people/main#autocomplete')
    expect(patch: '/people/27').to route_to('people/main#update', id: '27')
  end

  it 'uses the Building detail controller without shadowing grid and edit routes' do
    expect(get: '/buildings/27.json').to route_to('buildings/details#show', id: '27', format: 'json')
    expect(get: '/buildings/new').to route_to('buildings/main#new')
    expect(get: '/buildings/autocomplete').to route_to('buildings/main#autocomplete')
    expect(patch: '/buildings/27').to route_to('buildings/main#update', id: '27')
  end

  it 'keeps Census detail and editing on the same member URL' do
    record = { id: '27', year: '1910', jurisdiction: 'us' }
    expect(get: '/census/us/1910/27').to route_to('census_records/details#show', **record)
    expect(get: '/census/us/1910/27-historical-record').to route_to(
      'census_records/details#show', **record, slug: 'historical-record'
    )
    expect(patch: '/census/us/1910/27').to route_to('census_records/main#update', **record)
  end
end
