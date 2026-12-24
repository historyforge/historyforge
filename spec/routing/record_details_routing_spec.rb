# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Record detail routes', type: :routing do
  it 'has no dedicated route for the retired Census index rebuild' do
    expect(Rails.application.routes.url_helpers).not_to respond_to(:rebuild_index_path)
    expect(post: '/census/rebuild').to route_to('cms/pages#show', path: 'census/rebuild')
  end

  it 'keeps standard People detail, grid, and edit routes in MainController' do
    expect(get: '/people/27').to route_to('people/main#show', id: '27')
    expect(get: '/people/new').to route_to('people/main#new')
    expect(patch: '/people/27').to route_to('people/main#update', id: '27')
  end

  it 'keeps the People main controller to the seven REST actions' do
    actions = People::MainController.action_methods - ApplicationController.action_methods
    expect(actions).to contain_exactly(
      'index', 'show', 'new', 'create', 'edit', 'update', 'destroy'
    )
  end

  it 'routes the grid metadata and media autocomplete to their owning controllers' do
    expect(advanced_search_filters_people_path(format: :json)).to eq('/people/advanced_search_filters.json')
    expect(get: '/people/advanced_search_filters.json').to route_to(
      'people/grid#advanced_search_filters', format: 'json'
    )
    expect(autocomplete_people_path).to eq('/people/autocomplete')
    expect(get: '/people/autocomplete').to route_to('people/autocomplete#index')
  end

  it 'routes the existing People navigation URLs to NavigationController' do
    %w[previous return_to_search next].each do |action|
      expect(get: "/people/27/#{action}").to route_to("people/navigation##{action}", id: '27')
      expect(get: "/people/27/#{action}.json").not_to be_routable
    end
  end

  it 'routes People CSV requests separately from the HTML list' do
    expect(get: people_path).to route_to('people/main#index')
    expect(people_path(format: :csv)).to eq('/people.csv')
    expect(get: '/people.csv').to route_to('people/exports#index', format: 'csv')
    expect(post: download_people_csv_path).to route_to('people/exports#index', format: 'csv')
  end

  it 'exposes the columns action only on controllers that own a column endpoint' do
    expect(People::MainController.action_methods).not_to include('columns')
    expect(People::NavigationController.action_methods).not_to include('columns')
    expect(Buildings::MainController.action_methods).not_to include('columns')
    expect(CensusRecords::MainController.action_methods).not_to include('columns')
    [People::GridController, Buildings::GridController, CensusRecords::GridController].each do |controller|
      expect(controller.action_methods).to include('columns')
    end
  end

  it 'keeps standard Building detail, grid, and edit routes in MainController' do
    expect(get: '/buildings/27').to route_to('buildings/main#show', id: '27')
    expect(get: '/buildings').to route_to('buildings/main#index')
    expect(get: '/buildings/grid.json').to route_to('buildings/grid#index', format: 'json')
    expect(post: '/buildings/columns').to route_to('buildings/grid#columns')
    expect(get: '/buildings/advanced_search_filters.json').to route_to(
      'buildings/grid#advanced_search_filters', format: 'json'
    )
    expect(get: '/buildings/new').to route_to('buildings/main#new')
    expect(patch: '/buildings/27.json').to route_to('buildings/main#update', id: '27', format: 'json')
  end

  it 'routes the Buildings lookup and photograph variant URLs to their owning controllers' do
    expect(autocomplete_buildings_path).to eq('/buildings/autocomplete')
    expect(get: autocomplete_buildings_path).to route_to('buildings/autocomplete#index')
    expect(get: predecessor_options_buildings_path).to route_to('buildings/predecessor_options#index')
    expect(get: photo_path(27, style: 'quarter', device: 'desktop')).to route_to(
      'buildings/photo_variants#show', id: '27', style: 'quarter', device: 'desktop'
    )
  end

  it 'keeps the Buildings main controller to the seven REST actions' do
    routes = Rails.application.routes.routes.select { |route| route.defaults[:controller] == 'buildings/main' }
    actions = routes.map { |route| route.defaults.fetch(:action) }.uniq
    expect(actions).to contain_exactly('index', 'show', 'new', 'create', 'edit', 'update', 'destroy')
  end

  it 'routes standalone and bulk building review to the reviews controller' do
    expect(put: review_building_path(27)).to route_to('buildings/reviews#create', id: '27')
    expect(post: bulk_review_buildings_path).to route_to('buildings/reviews#bulk_create')
  end

  it 'routes Building CSV requests separately from the HTML list' do
    expect(buildings_path(format: :csv)).to eq('/buildings.csv')
    expect(get: '/buildings.csv').to route_to('buildings/exports#index', format: 'csv')
    expect(post: download_buildings_csv_path).to route_to('buildings/exports#index', format: 'csv')
  end

  it 'routes the existing Buildings navigation URLs to NavigationController' do
    %w[previous return_to_search next].each do |action|
      expect(get: "/buildings/27/#{action}").to route_to("buildings/navigation##{action}", id: '27')
      expect(get: "/buildings/27/#{action}.json").not_to be_routable
    end
  end

  it 'routes the Forge building reads to their own actions' do
    expect(get: '/forge/buildings.json').to route_to('forge/buildings#index', format: 'json')
    expect(get: '/forge/buildings/27.json').to route_to('forge/buildings#show', id: '27', format: 'json')
    expect(get: '/forge/buildings/27/photos.json').to route_to('forge/building_photos#show', id: '27', format: 'json')
    expect(get: '/forge/buildings/27/address.json').to route_to('forge/buildings#address', id: '27', format: 'json')
  end

  it 'keeps Census detail and editing on the same member URL' do
    record = { id: '27', year: '1910', jurisdiction: 'us' }
    expect(get: '/census/us/1910/27').to route_to('census_records/main#show', **record)
    expect(get: '/census/us/1910/27-historical-record').to route_to(
      'census_records/main#show', **record, slug: 'historical-record'
    )
    expect(patch: '/census/us/1910/27').to route_to('census_records/main#update', **record)
  end

  it 'routes only the seven REST actions to Census Main' do
    routes = Rails.application.routes.routes.select { |route| route.defaults[:controller] == 'census_records/main' }
    expect(routes.map { |route| route.defaults.fetch(:action) }.uniq)
      .to contain_exactly('index', 'show', 'new', 'create', 'edit', 'update', 'destroy')
  end

  it 'routes both Census list CSV entry points and the verified POST to ExportsController' do
    options = { jurisdiction: 'us', year: '1910', format: 'csv' }
    expect(census_search_path(year: 1910, format: :csv)).to eq('/census/us/1910/search.csv')
    expect(get: '/census/us/1910.csv').to route_to('census_records/exports#index', **options)
    expect(get: '/census/us/1910/search.csv').to route_to('census_records/exports#index', **options)
    expect(post: '/census/us/1910/search.csv').to route_to('census_records/exports#index', **options)
    expect(post: '/census/us/1910/summary.csv').to route_to('census_records/summaries#show', **options)
  end

  it 'keeps the Census transcription suggestion paths on their schedule' do
    options = { jurisdiction: 'us', year: '1880' }
    expect(get: autocomplete_census_records_path(year: 1880)).to route_to('census_records/autocomplete#index', **options)
    expect(get: building_autocomplete_census_records_path(year: 1880)).to route_to(
      'census_records/autocomplete#buildings', **options
    )
  end

  it 'routes both Census review actions to their own controller' do
    options = { jurisdiction: 'us', year: '1910' }
    expect(put: reviewed_census_record_path(year: 1910, id: 27)).to route_to(
      'census_records/reviews#create', **options, id: '27'
    )
    expect(post: bulk_review_census_records_path(year: 1910)).to route_to(
      'census_records/reviews#bulk_create', **options
    )
  end

  it 'routes canonical Census navigation to its own controller' do
    %w[previous return_to_search next].each do |action|
      path = "/census/us/1910/27/#{action}"
      expect(get: path).to route_to(
        "census_records/navigation##{action}", jurisdiction: 'us', year: '1910', id: '27'
      )
      expect(get: "#{path}.json").not_to be_routable
    end
  end

  it 'routes Census filter metadata separately from the grid and HTML detail' do
    expect(get: '/census/us/1910/advanced_search_filters.json').to route_to(
      'census_records/search_filters#show', jurisdiction: 'us', year: '1910', format: 'json'
    )
    expect(get: '/census/us/1910/grid.json').to route_to(
      'census_records/grid#index', jurisdiction: 'us', year: '1910', format: 'json'
    )
    expect(post: columns_census_records_path(year: 1910)).to route_to(
      'census_records/grid#columns', jurisdiction: 'us', year: '1910'
    )
    expect(get: '/census/us/1910/search.json').to route_to(
      'census_records/main#index', jurisdiction: 'us', year: '1910', format: 'json'
    )
  end
end
