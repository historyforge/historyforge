# frozen_string_literal: true

require 'rails_helper'
require 'csv'

RSpec.describe 'Building grid', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  let(:sort) { { '0' => { colId: 'name', sort: 'asc' } } }

  def load_grid(**criteria)
    get buildings_path, params: criteria
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def rows(url, **range)
    get url, params: range
    expect(response).to have_http_status(:ok)
    response.parsed_body.pluck('street_address')
  end

  def csv_ids(page, **range)
    download_csv page.at_css('[data-grid-csv]')['href'], **range
    expect(response).to have_http_status(:ok)
    CSV.parse(response.body).drop(1).map { |row| row.last.to_i }
  end

  it 'compares the rendered grid blocks, Next and the verified CSV without changing preferences' do
    user = create(:active_user)
    sign_in user
    matching = 103.times.map { |index| create(:building, :reviewed, name: format('Warehouses %03d', index)) }
    create(:building, :reviewed, name: 'Other')
    fields = %w[street_address city]
    post columns_buildings_path, params: { f: fields }
    expect(response).to have_http_status(:see_other)
    page = load_grid(s: { name_start: 'Warehouses' }, sort:)
    grid = page.at_css('#grid')
    url = grid['data-results-url']
    expect(URI.parse(url).path).to eq(grid_buildings_path(format: :json))
    expect(grid['data-filters-url']).to eq(advanced_search_filters_buildings_path(format: :json))
    preference = user.search_params.sole
    saved = preference.params

    first = rows(url)
    second = rows(url, from: 100, to: 200)
    expect(first.size).to eq(100)
    expect(second.size).to eq(3)
    expect(rows(url, to: 500)).to eq(first)
    expect(rows(url, from: 100)).to eq(second)
    expect(rows(url, from: 100, to: 99)).to be_empty
    expect((first + second).pluck('id')).to eq(matching.map(&:id))

    navigation = Rack::Utils.parse_nested_query(URI.parse(first.last.fetch('href')).query).fetch('navigation')
    get next_building_path(matching[99], navigation:)
    expect(response).to redirect_to(second.first.fetch('href'))
    expect(csv_ids(page, from: 100, to: 101)).to eq(matching.map(&:id))
    expect(preference.reload.params).to eq(saved)
  end

  it 'deduplicates matching addresses before slicing rows or exporting' do
    sign_in create(:active_user)
    address = { name: 'Cayuga', prefix: nil, suffix: 'St' }
    first = create(:building, :reviewed, name: 'Alpha', addresses: [
      build(:address, **address, house_number: '10', is_primary: true),
      build(:address, **address, house_number: '12', is_primary: false)
    ])
    second = create(:building, :reviewed, name: 'Bravo', addresses: [build(:address, **address, house_number: '20')])

    page = load_grid(s: { street_name_eq: 'Cayuga' }, sort:)
    expect(page.text).to include('2 matching records')
    url = page.at_css('#grid')['data-results-url']
    expect(rows(url, from: 0, to: 1).pluck('id')).to eq([first.id])
    expect(rows(url, from: 1, to: 2).pluck('id')).to eq([second.id])
    expect(rows(url, from: 2, to: 3)).to be_empty
    expect(csv_ids(page)).to eq([first.id, second.id])
  end

  it 'slices only the five nearest rows and exports all five' do
    sign_in create(:active_user)
    nearby = 6.times.map do |index|
      create(:building, :reviewed, name: "Nearby #{index}", lat: -42.50002 - index * 0.0001, lon: 71.20002)
    end
    page = load_grid(near: '-42.5+71.2', sort:)
    url = page.at_css('#grid')['data-results-url']
    expect(rows(url, from: 0, to: 2).pluck('id')).to eq(nearby.first(2).map(&:id))
    expect(rows(url, from: 2, to: 100).pluck('id')).to eq(nearby[2...5].map(&:id))
    expect(rows(url, from: 5, to: 7)).to be_empty
    expect(csv_ids(page)).to eq(nearby.first(5).map(&:id))
  end

  it 'uses record read permissions in the grid and export' do
    user = create(:active_user)
    published = create(:building, :reviewed, name: 'Alpha')
    owned = create(:building, created_by: user, name: 'Bravo')
    private_building = create(:building, name: 'Charlie')

    page = load_grid(sort:)
    expect(rows(page.at_css('#grid')['data-results-url']).pluck('id')).to eq([published.id])
    expect(page.at_css('[data-grid-csv]')).to be_nil

    sign_in user
    page = load_grid(sort:)
    expect(rows(page.at_css('#grid')['data-results-url']).pluck('id')).to eq([published.id, owned.id])
    expect(csv_ids(page)).to eq([published.id, owned.id])

    sign_out user
    sign_in create(:administrator)
    page = load_grid(sort:)
    expect(rows(page.at_css('#grid')['data-results-url']).pluck('id')).to eq([published.id, owned.id, private_building.id])
    expect(csv_ids(page)).to eq([published.id, owned.id, private_building.id])
  end

  it 'shows another user’s draft building to a reviewer on the detail page and grid' do
    owner = create(:active_user)
    building = create(:building, created_by: owner, name: 'Draft Foundry')
    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    reader = create(:active_user)
    grid_url = grid_buildings_path(format: :json)

    sign_in reader
    get building_path(building)
    expect(response).to redirect_to(root_path)
    expect(rows(grid_url)).to be_empty

    sign_out reader
    sign_in reviewer
    get building_path(building)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).to include('Draft Foundry')
    expect(rows(grid_url).pluck('id')).to eq([building.id])
  end

  it 'authorizes rows, column changes, and metadata' do
    ability = Ability.new(nil)
    ability.cannot :read, Building
    allow_any_instance_of(Buildings::GridController).to receive(:current_ability).and_return(ability)

    get grid_buildings_path(format: :json)
    expect(response).to redirect_to(root_path)
    get advanced_search_filters_buildings_path(format: :json)
    expect(response).to redirect_to(root_path)
    post columns_buildings_path, params: { f: ['city'] }
    expect(response).to redirect_to(root_path)
    expect(session[:searches]).to be_nil
  end

  it 'runs the existing index input guard before building the grid search' do
    expect(Buildings::SearchCriteria).not_to receive(:new)
    get grid_buildings_path(format: :json), params: { term: 'select' }
    expect(response).to have_http_status(:not_found)
  end

  it 'keeps a supplied bulk review range' do
    sign_in create(:administrator)
    first, second, third = Array.new(3) { |index| create(:building, name: "Review #{index}") }

    post bulk_review_buildings_path, params: { from: 1, to: 2, sort: }
    expect(response).to have_http_status(:redirect)
    expect(first.reload).not_to be_reviewed
    expect(second.reload).to be_reviewed
    expect(third.reload).not_to be_reviewed
  end
end
