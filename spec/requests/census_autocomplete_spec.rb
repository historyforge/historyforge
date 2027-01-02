# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census transcription autocomplete', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  it 'returns the first 15 distinct names in alphabetical order for each name field' do
    set_census_publication(1920, public: true, private: false)
    suffixes = ('a'..'q').to_a
    (suffixes.reverse + ['a']).each do |suffix|
      create(:person, first_name: "Ada#{suffix}", middle_name: "Ben#{suffix}", last_name: "Cole#{suffix}")
    end

    { first_name: 'Ada', middle_name: 'Ben', last_name: 'Cole' }.each do |attribute, prefix|
      get autocomplete_census_records_path(year: 1920), params: { attribute:, term: prefix.downcase }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(suffixes.first(15).map { |suffix| "#{prefix}#{suffix}" })
    end
  end

  it 'ignores internal columns and non-scalar field names before querying recorded values' do
    path = autocomplete_census_records_path(year: 1920)
    expect(Census1920Record).not_to receive(:ransack)
    ['created_by_id', 'id', ['city']].each do |field|
      get path, params: { attribute: field, term: '1' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end
  end

  it 'returns recorded attribute values from readable rows' do
    set_census_publication(1920, public: true, private: false)
    viewer = create(:active_user)
    sign_in viewer
    create(:census1920_record, city: 'South Hill', reviewed_at: Time.current)
    create(:census1920_record, city: 'South Lansing', created_by: viewer)
    create(:census1920_record, city: 'South Danby')
    path = autocomplete_census_records_path(year: 1920)
    get path, params: { attribute: 'city', term: 'South' }
    expect(response.parsed_body).to contain_exactly('South Hill', 'South Lansing')

    get path, params: { attribute: 'city', term: 'Unmatched Place' }
    expect(response.parsed_body).to eq([])
  end

  it 'returns readable buildings for the submitted address and locality' do
    locality, other_locality = create_list(:locality, 2)
    attributes = { house_number: '405', name: 'Tioga', prefix: 'N', suffix: 'St' }
    match = create(:building, :reviewed, locality:, addresses: [build(:address, **attributes)])
    create(:building, :reviewed, locality: other_locality, addresses: [build(:address, **attributes)])
    create(:building, locality:, addresses: [build(:address, **attributes, house_number: '407')])
    path = building_autocomplete_census_records_path(year: 1880)

    get path, params: { street: 'Tioga', house: '405', locality_id: locality.id }
    expect(response.parsed_body.sole).to include('id' => match.id, 'name' => '405 N Tioga St Ithaca')

    get path, params: { street: 'Unmatched Street', locality_id: locality.id }
    expect(response.parsed_body).to eq([])

    get autocomplete_census_records_path(year: 1880), params: { attribute: 'street_house_number', term: '40' }
    expect(response.parsed_body).to eq(['405'])
  end

  it 'lets transcribers reuse a draft building created by another census taker' do
    set_census_publication(1910, public: true, private: false)
    creator, transcriber = create_list(:census_taker, 2)
    editor = create(:active_user)
    editor.add_role(Role.find_by(name: 'editor'))
    reader = create(:active_user)
    locality = create(:locality)
    street = 'Lantern Walk'
    household = {
      last_name: 'Bell', county: 'Tompkins', page_number: 3, page_side: 'A',
      enum_dist: '12', locality_id: locality.id, family_id: '15', dwelling_number: '8',
      city: 'Ithaca', street_house_number: '405', street_name: street, street_suffix: 'St'
    }
    street_path = autocomplete_census_records_path(year: 1910)
    building_path_for_census = building_autocomplete_census_records_path(year: 1910)
    street_query = { attribute: 'street_name', term: 'Lantern' }
    building_query = { street:, house: '405', locality_id: locality.id }

    sign_in creator
    first_attributes = household.merge(
      first_name: 'Clara', line_number: 1, relation_to_head: 'Head', ensure_building: '1'
    )
    expect do
      post census1910_records_path, params: { census_record: first_attributes }
    end.to change(Building, :count).by(1)
    expect(response).to have_http_status(:redirect)
    first_resident = Census1910Record.find_by!(created_by: creator, first_name: 'Clara')
    building = first_resident.building
    expect(building).to be_present
    expect(building).not_to be_reviewed
    sign_out creator

    [[transcriber, 'Alice', 2, 'Daughter'], [editor, 'Henry', 3, 'Son']].each do |operator, first_name, line_number, relation|
      sign_in operator
      get street_path, params: street_query
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([street])
      get building_path_for_census, params: building_query
      expect(response).to have_http_status(:ok)
      selected_id = response.parsed_body.sole.fetch('id')
      expect(selected_id).to eq(building.id)

      attributes = household.merge(first_name:, line_number:, relation_to_head: relation, building_id: selected_id)
      expect do
        post census1910_records_path, params: { census_record: attributes }
      end.not_to change(Building, :count)
      resident = Census1910Record.find_by!(created_by: operator, first_name:)
      expect(response).to redirect_to(census1910_record_path(resident))
      expect(resident.building).to eq(building)
      expect(resident).not_to be_reviewed
      sign_out operator
    end

    expect(building.reload).not_to be_reviewed
    sign_in editor
    get building_path(building)
    expect(response).to redirect_to(root_path)
    sign_out editor

    [nil, reader].each do |viewer|
      sign_in viewer if viewer
      get street_path, params: street_query
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
      get building_path_for_census, params: building_query
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end
  end

  it 'checks schedule visibility before invoking either suggestion service' do
    set_census_publication(1880, public: false, private: false)
    expect(AttributeAutocomplete).not_to receive(:new)
    expect(Buildings::PossibleMatches).not_to receive(:perform)

    get autocomplete_census_records_path(year: 1880), params: { attribute: 'city', term: 'Ithaca' }
    expect(response).to redirect_to(root_path)
    get building_autocomplete_census_records_path(year: 1880), params: { street: 'Tioga' }
    expect(response).to redirect_to(root_path)
  end

  it 'offers drafts to transcribers in a private schedule and denies both endpoints when disabled' do
    author, transcriber = create_list(:census_taker, 2)
    locality = create(:locality)
    building = create(:building, locality:, created_by: author,
                                 addresses: [build(:address, house_number: '8', name: 'Quarry')])
    create(:census1920_record, created_by: author, locality:, building:, occupation: 'Bookbinder')
    suggestions = [
      [autocomplete_census_records_path(year: 1920), { attribute: 'occupation', term: 'Book' }, ['Bookbinder']],
      [building_autocomplete_census_records_path(year: 1920), { locality_id: locality.id, street: 'Quarry' },
       [a_hash_including('id' => building.id)]],
    ]

    set_census_publication(1920, public: false, private: true)
    suggestions.each do |path, params|
      get path, params: params
      expect(response).to redirect_to(root_path)
    end

    sign_in transcriber
    suggestions.each do |path, params, expected|
      get path, params: params
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to match(expected)
    end

    set_census_publication(1920, public: false, private: false)
    suggestions.each do |path, params|
      get path, params: params
      expect(response).to redirect_to(root_path)
    end
  end

  it 'labels a candidate using all its addresses for the chosen year' do
    set_census_publication(1880, public: true)
    locality = create(:locality)
    building = create(:building, :reviewed, locality:, addresses: [
      build(:address, house_number: '405', name: 'Quarry', prefix: nil, suffix: 'Rd'),
      build(:address, house_number: '405', name: 'Tioga', prefix: nil, suffix: 'St', year: 1910, is_primary: false)
    ])

    get building_autocomplete_census_records_path(year: 1880),
        params: { locality_id: locality.id, street: 'Tioga', house: '405' }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.sole).to include('id' => building.id, 'name' => '405 Quarry Rd Ithaca')
  end

  it 'labels a future-only candidate and the linked edit option with its earliest recorded address' do
    set_census_publication(1910, public: true)
    transcriber = create(:census_taker)
    locality = create(:locality)
    building = create(:building, locality:, addresses: [
      build(:address, house_number: '410', name: 'Quarry', prefix: nil, suffix: 'Rd', year: 1940),
      build(:address, house_number: '405', name: 'Quarry', prefix: nil, suffix: 'Rd', year: 1920, is_primary: false),
      build(:address, house_number: '407', name: 'Quarry', prefix: nil, suffix: 'Rd', year: 1920, is_primary: false)
    ])
    record = create(:census1910_record, locality:, building:, created_by: transcriber, street_name: 'Quarry',
                                        street_house_number: '405', street_suffix: 'Rd')
    sign_in transcriber

    get building_autocomplete_census_records_path(year: 1910),
        params: { locality_id: locality.id, street: record.street_name, house: record.street_house_number }

    label = '405 Quarry Rd Ithaca (as of 1920)'
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.sole).to include('id' => building.id, 'name' => label)

    get edit_census_record_path(year: 1910, id: record.id)

    expect(response).to have_http_status(:ok)
    selected = response.parsed_body.at_css('#building_id option[selected]')
    expect(selected['value']).to eq(building.id.to_s)
    expect(selected.text).to eq(label)
  end
end
