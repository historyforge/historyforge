# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Anonymous census record details' do
  around do |example|
    cache_flag = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = example.metadata.fetch(:detail_cache, '1')
    Dir.mktmpdir('census-browser-cache') do |directory|
      @detail_cache_directory = directory
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = cache_flag
  end

  before do
    store = ActiveSupport::Cache::FileStore.new(@detail_cache_directory)
    allow(Rails).to receive(:cache).and_return(store)
  end

  scenario 'loads the locality picker on demand and returns to the full record', :js do
    locality = create(:locality)
    other_locality = create(:locality)
    record = create(:census1910_record, locality:, reviewed_at: Time.current)
    navigation = { results: '1', s: { last_name_eq: record.last_name } }
    record_path = census_record_path(year: 1910, id: record.id, navigation:)
    picker = 'turbo-frame#header-locality-picker'
    label = 'li[data-locality-picker] a[data-locality-picker-label]'

    visit record_path

    expect(page).to have_css("h1", text: record.first_name)
    expect(page).to have_content('Census Scope')
    expect(page).to have_css('nav[aria-label="Record navigation"][data-record-navigation]', visible: :all)
    expect(page).to have_css("#{picker}[src][loading='lazy']", visible: :all)
    status = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      fetch(window.location.pathname).then(response => done(response.headers.get('X-HistoryForge-Detail-Cache')))
    JS
    expect(status).to eq('HIT')
    expect(page).to have_no_css("#{picker} form", visible: :all)

    page.execute_script("document.querySelector('h1').setAttribute('data-before-locality-submit', '')")
    click_link 'Localities', exact: true
    within(picker) do
      click_button other_locality.short_name, exact: true
    end

    expect(page).to have_no_css('h1[data-before-locality-submit]')
    expect(page).to have_current_path(record_path)
    expect(page).to have_css("h1", text: record.first_name)
    find(label).click
    expect(page).to have_css("#{picker} [aria-current='true']",
                            text: "#{other_locality.short_name} (current)")
    expect(page).to have_css(label, text: other_locality.short_name, exact_text: true)
  end

  scenario 'keeps explicit grid criteria through record navigation and browser history', :js, browser_human_check: true do
    locality = create(:locality)
    first = create(:census1910_record, locality:, last_name: 'Smith', line_number: 1, reviewed_at: Time.current)
    second = create(:census1910_record, locality:, last_name: 'Smith', line_number: 2, reviewed_at: Time.current)
    fallback = create(:census1910_record, locality:, last_name: 'Jones', line_number: 3, reviewed_at: Time.current)
    first_path = census_record_path(year: 1910, id: first.id)
    second_path = census_record_path(year: 1910, id: second.id)
    navigation_bar = 'nav[aria-label="Record navigation"][data-record-navigation]'
    search = census_search_path(year: 1910, results: '1', s: { last_name_eq: 'Smith' })

    visit first_path
    within('nav[aria-label="Record navigation"][data-record-navigation]') { click_link 'Previous' }
    expect(page).to have_current_path(census_record_path(year: 1910, id: fallback.id))

    visit search
    record_link = find(%(#grid a[href^="#{first_path}?"]))
    criteria = Rack::Utils.parse_nested_query(URI.parse(record_link[:href]).query).fetch('navigation')
    expect(criteria).to include('results' => '1', 's' => { 'last_name_eq' => 'Smith' })
    record_link.click

    expect(page).to have_current_path(first_path, ignore_query: true)
    other_tab = open_new_window
    within_window(other_tab) do
      visit census_search_path(year: 1910, s: { last_name_eq: 'Jones' })
      expect(page).to have_css(%(#grid a[href^="#{census_record_path(year: 1910, id: fallback.id)}?"]))
    end

    within(navigation_bar) { click_link 'Next' }
    expect(page).to have_current_path(second_path, ignore_query: true)
    expect(page).to have_css("h1", text: second.first_name)
    within(navigation_bar) do
      previous_path = previous_census_record_path(year: 1910, id: second.id)
      expect(page).to have_link('Previous', href: /#{Regexp.escape(previous_path)}\?/)
    end

    page.go_back
    expect(page).to have_current_path(first_path, ignore_query: true)
    expect(page).to have_css(navigation_bar)

    page.go_forward
    expect(page).to have_current_path(second_path, ignore_query: true)
    within(navigation_bar) { click_link 'Next' }
    expect(page).to have_current_path(first_path, ignore_query: true)
    within(navigation_bar) { click_link 'Previous' }
    expect(page).to have_current_path(second_path, ignore_query: true)
    within(navigation_bar) { click_link 'Return to search' }
    expect(page).to have_css(%(#grid a[href^="#{first_path}?"]))
    expect(page).to have_no_css(%(#grid a[href^="#{census_record_path(year: 1910, id: fallback.id)}?"]))

    visit census_record_path(year: 1910, id: fallback.id)
    within(navigation_bar) do
      expect(page).to have_link('Return to search', href: return_to_search_census_record_path(year: 1910, id: fallback.id))
      click_link 'Return to search'
    end
    expect(page).to have_css(%(#grid a[href^="#{census_record_path(year: 1910, id: fallback.id)}?"]))
    expect(page).to have_no_css(%(#grid a[href^="#{first_path}?"]))
  end

  scenario 'forwards explicit grid criteria with the detail cache disabled', :js, detail_cache: '0' do
    locality = create(:locality)
    first = create(:census1910_record, locality:, last_name: 'Smith', line_number: 1, reviewed_at: Time.current)
    create(:census1910_record, locality:, last_name: 'Jones', line_number: 2, reviewed_at: Time.current)
    second = create(:census1910_record, locality:, last_name: 'Smith', line_number: 3, reviewed_at: Time.current)
    first_path = census_record_path(year: 1910, id: first.id)
    second_path = census_record_path(year: 1910, id: second.id)
    navigation = { results: '1', s: { last_name_eq: 'Smith' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }

    visit census_record_path(year: 1910, id: first.id, navigation:)

    navigation_bar = 'nav[aria-label="Record navigation"][data-record-navigation]'
    within(navigation_bar) { click_link 'Next' }
    expect(page).to have_current_path(second_path, ignore_query: true)
    within(navigation_bar) { click_link 'Next' }
    expect(page).to have_current_path(first_path, ignore_query: true)
  end
end
