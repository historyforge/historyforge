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

  let(:picker) { 'li[data-locality-picker]' }
  let(:picker_frame) { 'turbo-frame#header-locality-picker' }
  let(:picker_label) { "#{picker} a[data-locality-picker-label]" }

  scenario 'loads the locality picker on demand and preserves the selection through browser history', :js do
    store = ActiveSupport::Cache::FileStore.new(@cache_directory)
    allow(Rails).to receive(:cache).and_return(store)
    locality = create(:locality)
    another_locality = create(:locality)
    person, neighbor = create_list(:person, 2, localities: [locality, another_locality])

    visit person_path(person)
    expect(page).to have_css("#{picker_frame}[src][loading=lazy]", visible: :all)
    expect(page).to have_no_css("#{picker_frame} form", visible: :all)
    within(picker) do
      click_link 'Localities', exact: true
      click_button locality.short_name, exact: true
    end

    expect(page).to have_current_path(person_path(person))
    expect(page).to have_css(picker_label, exact_text: 'Localities')
    click_link 'Next', exact: true
    expect(page).to have_current_path(person_path(neighbor))
    page.go_back
    expect(page).to have_current_path(person_path(person))
    within(picker) { click_link 'Localities', exact: true }
    expect(page).to have_css("#{picker_frame} [aria-current=true]", exact_text: "#{locality.short_name} (current)")
    expect(page).to have_css(picker_label, exact_text: locality.short_name)

    page.go_forward
    expect(page).to have_current_path(person_path(neighbor))
    within(picker) do
      click_link 'Localities', exact: true
      click_button 'Show All', exact: true
    end

    expect(page).to have_current_path(person_path(neighbor))
    expect(page).to have_css(picker_label, exact_text: 'Localities')
  end

  scenario 'uses grid navigation links on a shared Person page', :js do
    store = ActiveSupport::Cache::FileStore.new(@cache_directory)
    allow(Rails).to receive(:cache).and_return(store)
    locality, other_locality = create_list(:locality, 2)
    person = create(:person, last_name: 'Smith', localities: [locality])
    create(:person, last_name: 'Other', localities: [locality])
    neighbor = create(:person, last_name: 'Smith', localities: [locality, other_locality])
    navigation = { results: '1', s: { names_last_name_eq: 'Smith' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    filtered_path = person_path(person, navigation:)

    requests = []
    capture = ->(*args) do
      request = args.last.fetch(:request)
      requests << [request.path_info, request.query_parameters['return_to'], request.headers['Turbo-Frame']]
    end

    ActiveSupport::Notifications.subscribed(capture, 'start_processing.action_controller') do
      visit person_path(person)
      visit filtered_path
      page.execute_script("document.querySelector('h1').setAttribute('data-before-locality-submit', '')")
      within(picker) do
        click_link 'Localities', exact: true
        click_button locality.short_name, exact: true
      end
      expect(page).to have_no_css('h1[data-before-locality-submit]')
      expect(page).to have_current_path(filtered_path)
      expect(page).to have_css(picker_label, exact_text: 'Localities')
      other_tab = open_new_window
      within_window(other_tab) do
        other_search = people_path(s: { names_last_name_eq: 'Other' })
        visit other_search
        expect(page).to have_current_path(other_search)
        expect(page).to have_css('#grid')
      end

      within('nav[aria-label="Record navigation"][data-record-navigation]') do
        expect(page).to have_link('Next', href: next_person_path(person, navigation:))
        click_link 'Next', exact: true
      end
      expect(page).to have_current_path(person_path(neighbor, navigation:))
      within('nav[aria-label="Record navigation"]') do
        expect(page).to have_link('Previous', exact: true)
        click_link 'Return to search', exact: true
      end
      expect(page).to have_current_path(people_path(navigation))
    end

    expect(requests).to include(
      [next_person_path(person), nil, nil],
      [person_path(neighbor), nil, nil],
      [return_to_search_person_path(neighbor), nil, nil],
      [picker_localities_path, filtered_path, 'header-locality-picker']
    )
  end
end
