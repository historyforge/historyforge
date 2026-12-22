# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Anonymous Person detail pages' do
  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    Dir.mktmpdir('people-browser-cache') do |directory|
      @cache_directory = directory
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  scenario 'updates the live locality label after changing and clearing the selection', :js do
    store = ActiveSupport::Cache::FileStore.new(@cache_directory)
    allow(Rails).to receive(:cache).and_return(store)
    locality = create(:locality)
    another_locality = create(:locality)
    person, neighbor = create_list(:person, 2, localities: [locality, another_locality])
    menu = 'turbo-frame#person-record-localities'

    visit person_path(person)
    expect(page).to have_css("#{menu} form", visible: :all)
    within(menu) do
      click_link 'Localities', exact: true
      click_button locality.short_name, exact: true
    end

    expect(page).to have_current_path(person_path(person))
    expect(page).to have_css("#{menu} .dropdown-toggle", text: locality.short_name, exact_text: true)
    click_link 'Next', exact: true
    expect(page).to have_current_path(person_path(neighbor))
    within(menu) do
      click_link locality.short_name, exact: true
      click_button 'Show All', exact: true
    end

    expect(page).to have_current_path(person_path(neighbor))
    expect(page).to have_css("#{menu} .dropdown-toggle", text: 'Localities', exact_text: true)
  end

  scenario 'loads the grid navigation on a shared Person page', :js do
    store = ActiveSupport::Cache::FileStore.new(@cache_directory)
    allow(Rails).to receive(:cache).and_return(store)
    person = create(:person, last_name: 'Smith')
    create(:person, last_name: 'Other')
    neighbor = create(:person, last_name: 'Smith')
    navigation = { results: '1', s: { names_last_name_eq: 'Smith' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }

    requests = []
    capture = ->(*args) do
      request = args.last.fetch(:request)
      requests << [request.path_info, request.query_parameters['record_fragment'], request.headers['Turbo-Frame']]
    end

    ActiveSupport::Notifications.subscribed(capture, 'start_processing.action_controller') do
      visit person_path(person)
      visit person_path(person, navigation:)
      within('turbo-frame#person-record-navigation[src*="record_fragment=navigation"]') do
        expect(page).to have_link('Next', href: next_person_path(person, navigation:))
        click_link 'Next', exact: true
      end
      expect(page).to have_current_path(person_path(neighbor, navigation:))
    end

    expect(requests).to include(
      [person_path(person), 'navigation', 'person-record-navigation'],
      [next_person_path(person), nil, nil],
      [person_path(neighbor), nil, nil]
    )
    expect(requests.select { |_, fragment, frame| frame && !fragment }).to be_empty
  end

end
