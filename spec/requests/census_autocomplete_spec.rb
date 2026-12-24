# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census transcription autocomplete', type: :request do
  it 'ignores internal columns and non-scalar field names before querying recorded values' do
    path = autocomplete_census_records_path(year: 1920)
    expect(Census1920Record).not_to receive(:ransack)
    ['created_by_id', 'id', ['city']].each do |field|
      get path, params: { attribute: field, term: '1' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end
  end

  it 'returns recorded attribute values and an empty array when none match' do
    create(:census1920_record, city: 'Trumansburg')
    path = autocomplete_census_records_path(year: 1920)
    get path, params: { attribute: 'city', term: 'Trum' }
    expect(response.parsed_body).to eq(['Trumansburg'])

    get path, params: { attribute: 'city', term: 'Unmatched Place' }
    expect(response.parsed_body).to eq([])
  end

  it 'returns a building only for the submitted address and locality' do
    locality, other_locality = create_list(:locality, 2)
    attributes = { house_number: '405', name: 'Tioga', prefix: 'N', suffix: 'St' }
    match = create(:building, locality:, addresses: [build(:address, **attributes)])
    create(:building, locality: other_locality, addresses: [build(:address, **attributes)])
    path = building_autocomplete_census_records_path(year: 1880)

    get path, params: { street: 'Tioga', house: '405', locality_id: locality.id }
    expect(response.parsed_body.sole).to include('id' => match.id, 'name' => '405 N Tioga St Ithaca')

    get path, params: { street: 'Unmatched Street', locality_id: locality.id }
    expect(response.parsed_body).to eq([])
  end

  it 'checks schedule visibility before invoking either suggestion service' do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1880).and_return(false)
    expect(AttributeAutocomplete).not_to receive(:new)
    expect(Buildings::PossibleMatches).not_to receive(:perform)

    get autocomplete_census_records_path(year: 1880), params: { attribute: 'city', term: 'Ithaca' }
    expect(response).to redirect_to(root_path)
    get building_autocomplete_census_records_path(year: 1880), params: { street: 'Tioga' }
    expect(response).to redirect_to(root_path)
  end
end
