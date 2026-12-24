# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building reviews', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:reviewer) { create(:builder) }
  let(:building) { create(:building) }

  it 'publishes a building once and preserves its original reviewer on repeat' do
    sign_in reviewer
    put review_building_path(building)
    expect(response).to redirect_to(building_path(building))
    expect(building.reload.reviewed_by).to eq(reviewer)
    published_at = building.reviewed_at

    sign_in create(:administrator)
    put review_building_path(building)
    expect(building.reload).to have_attributes(reviewed_by: reviewer, reviewed_at: published_at)
  end

  it 'reports standalone publication failure and keeps the building unreviewed' do
    sign_in reviewer
    building.update_columns(name: 'X' * 256)
    put review_building_path(building)
    expect(response).to redirect_to(building_path(building))
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('Building could not be reviewed')
    expect(building.reload).not_to be_reviewed
  end

  it 'reports partial bulk failures on the grid after preserving successful reviews' do
    sign_in reviewer
    invalid = create(:building)
    invalid.update_columns(name: 'X' * 256)
    valid = create(:building)

    post bulk_review_buildings_path, headers: { 'HTTP_REFERER' => buildings_url }
    expect(response).to redirect_to(buildings_path)
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text)
      .to include('1 building marked as reviewed.', 'Could not review 1 building.')
    expect(valid.reload).to be_reviewed
    expect(invalid.reload).not_to be_reviewed
  end

  it 'reviews the same unique, ordered Buildings as the displayed grid range' do
    sign_in reviewer
    locality = create(:locality)
    other_locality = create(:locality)
    first = create(:building, name: 'Alfa', locality:, addresses: [
      build(:address, name: 'Quincy', is_primary: true, house_number: '10'),
      build(:address, name: 'Quincy', is_primary: false, house_number: '12'),
    ])
    second, third, fourth, fifth = %w[Bravo Charlie Delta Echo].map do |name|
      addresses = [build(:address, name: 'Quincy')]
      addresses << build(:address, name: 'Quincy', is_primary: false) if name == 'Charlie'
      create(:building, name:, locality:, addresses:)
    end
    elsewhere = create(:building, name: 'Foxtrot', locality: other_locality,
                                  addresses: [build(:address, name: 'Quincy')])
    off_filter = create(:building, name: 'Golf', locality:, addresses: [build(:address, name: 'Cayuga')])
    sort = { '0' => { colId: 'name', sort: 'desc' } }
    search = buildings_path(locality_slug: locality.slug, s: { street_name_eq: 'Quincy' }, sort:)
    get search
    expect(response).to have_http_status(:ok)
    grid_url = URI.parse(response.parsed_body.at_css('#grid')['data-results-url'])
    query = Rack::Utils.parse_nested_query(grid_url.query).merge('from' => '1', 'to' => '3')
    get grid_url.path, params: query
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.map { |row| row.fetch('street_address').fetch('id') }).to eq([fourth.id, third.id])

    post bulk_review_buildings_path, params: query, headers: { 'HTTP_REFERER' => search }
    expect(response).to redirect_to(search)
    [third, fourth].each { |record| expect(record.reload.reviewed_by).to eq(reviewer) }
    [first, second, fifth, elsewhere, off_filter].each { |record| expect(record.reload).not_to be_reviewed }
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('2 buildings marked as reviewed.')
  end

  it 'requires review permission independently of edit permission' do
    sign_in reviewer
    ability = Ability.new(reviewer)
    ability.cannot :review, Building
    allow_any_instance_of(Buildings::MainController).to receive(:current_ability).and_return(ability)
    allow_any_instance_of(Buildings::ReviewsController).to receive(:current_ability).and_return(ability)

    put review_building_path(building)
    expect(response).to redirect_to(root_path)
    post bulk_review_buildings_path
    expect(response).to redirect_to(root_path)
    patch building_path(building), params: { commit: 'Review', building: { name: 'Ordinary edit' } }
    expect(response).to redirect_to(building_path(building))
    expect(building.reload).to have_attributes(name: 'Ordinary edit', reviewed_at: nil)
  end

  it 'keeps validation errors and allows an ordinary save after a failed form submission' do
    sign_in reviewer
    patch building_path(building), params: { commit: 'Save', building: { name: 'X' * 256, notes: 'Submitted notes' } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.at_css('input[type="submit"][value="Review"]')).to be_nil
    expect(response.parsed_body.at_css('#building_notes').text).to include('Submitted notes')
    expect(building.reload).not_to be_reviewed

    patch building_path(building), params: { commit: 'Save', building: { name: 'Ordinary save' } }
    expect(response).to redirect_to(building_path(building))
    expect(building.reload).to have_attributes(name: 'Ordinary save', reviewed_at: nil)
  end

  it 'keeps an invalid history edit and a stale history edit unpublished' do
    sign_in reviewer
    destination = create(:building, :reviewed, locality: create(:locality))
    building.update!(architects_list: 'Original Architect')
    [
      { revision: building.history_revision, error: 'must be a building in the same locality' },
      { revision: 'stale', error: 'Predecessors changed while you were editing' },
    ].each do |scenario|
      patch building_path(building), params: {
        commit: 'Save',
        building: {
          name: 'Submitted edit', architects_list: 'Submitted Architect', history_revision: scenario.fetch(:revision),
          combination_destination: { building_id: destination.id, year: 1920 },
        },
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(scenario.fetch(:error))
      expect(response.parsed_body.at_css('#building_name')['value']).to eq('Submitted edit')
      expect(building.reload).not_to be_reviewed
      expect(building.architects_list).to eq('Original Architect')
    end
  end
end
