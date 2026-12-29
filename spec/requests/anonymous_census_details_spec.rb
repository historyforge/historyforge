# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Anonymous Census detail pages', :unverified, type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers
  include_context 'Verified visitor'

  let(:record) { create(:census1910_record, reviewed_at: Time.current, first_name: 'Mabel', middle_name: nil, last_name: 'Brown') }
  let(:path) { census_record_path(year: 1910, id: record.id) }
  let(:filter) { { last_name_eq: 'Brown' } }
  let(:sort) { { '0' => { colId: 'id', sort: 'asc' } } }

  def document
    Nokogiri::HTML(response.body)
  end

  CensusYears.each do |year|
    it "renders the #{year} historical record in the initial HTML" do
      attributes = { locality: create(:locality), first_name: 'Abigail', last_name: 'Brown', family_id: '1',
                     page_number: 1, page_side: 'A', line_number: 1, reviewed_at: Time.current }
      attributes[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      attributes.merge!(relation_to_head: 'Head', enum_dist: '1') if year >= 1880
      census_record = create(:"census#{year}_record", **attributes)
      child = attributes.merge(first_name: 'Lucy', middle_name: nil, line_number: 2, sex: 'F', age: nil)
      child[:relation_to_head] = 'Daughter' if year >= 1880
      child[year == 1950 ? :birth_month : :age_months] = 4
      member = create(:"census#{year}_record", **child)
      record_path = census_record_path(year:, id: census_record.id)
      get record_path

      expect(response).to have_http_status(:ok)
      expect(document.at_css('h1').text).to eq(CensusRecords::DisplayFields.new(census_record).name)
      expect(document.css('.card-header').map { |heading| heading.text.strip }).to include(a_string_ending_with('Census Scope'), 'Location')
      row = document.at_css("tr:has(a[href='#{polymorphic_path(member)}'])")
      expect(row.at_css('a').text).to include('Lucy', 'Brown')
      expect(row.css('td')[2].text).to eq(year == 1950 ? '<1' : '4mo')
      expect(row.css('td')[3].text).to eq('Daughter') if year >= 1880
      expect(document.at_css('nav[aria-label="Record navigation"][data-record-navigation]')).to be_present
    end
  end

  it 'renders stable public HTML across saved search, locality, and flash state' do
    other_locality = create(:locality)
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(true)
    get path

    expect(response).to have_http_status(:ok)
    html = document
    navigation = html.at_css('nav[aria-label="Record navigation"][data-record-navigation]')
    localities = html.at_css('li[data-locality-picker] turbo-frame#header-locality-picker')
    expect(navigation).to be_present
    expect(localities).to be_present
    expect(localities['loading']).to eq('lazy')
    expect(localities['src']).to be_nil
    expect(html.at_css('h1').text).to eq('Brown, Mabel')
    expect(URI.parse(html.at_css('link[rel="canonical"]')['href']).request_uri).to eq(path)
    expect(html.at_css('meta[name^="csrf-"], input[name="authenticity_token"]')).to be_nil
    expect(html.at_css('#main-header').text).to include('Localities')
    expect(html.at_css("#main-header form[action='#{set_locality_path(other_locality)}']")).to be_nil
    expect(response.headers['Set-Cookie']).to be_nil

    fresh_body = response.body
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(false)
    verify_visitor
    put set_locality_path(other_locality)
    get census_search_path(year: 1910), params: { s: filter }
    expect(response).to have_http_status(:ok)
    get census_record_path(year: 1910, id: create(:census1910_record, locality: record.locality).id)
    expect(response).to redirect_to(root_path)
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(true)

    expect(SearchNavigationNeighbors).not_to receive(:new)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq(fresh_body)
    expect(response.headers['Set-Cookie']).to be_nil
  end

  it 'serves the public document and private picker for wildcard Accept headers' do
    create(:locality)
    get path
    public_html = response.body

    get path, headers: { 'Accept' => '*/*' }
    expect(response.body).to eq(public_html)

    get picker_localities_path(return_to: path), headers: { 'Accept' => '*/*' }
    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(document.at_css('turbo-frame#header-locality-picker form')).to be_present
    expect(document.at_css('h1')).to be_nil
  end

  it 'resolves the current search on click and gives explicit criteria precedence' do
    year = 1910
    return_path = return_to_search_census_record_path(year:, id: record.id)
    landing_path = census_records_path(year:)
    search_path = census_search_path(year:)

    get return_path
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(landing_path)
    expect(response.headers['Cache-Control']).to include('no-store')

    verify_visitor
    get search_path, params: { s: filter, sort: }
    expect(response).to have_http_status(:ok)
    expect(response.headers['Set-Cookie'].to_s).not_to include('hf_census_navigation')

    get return_path, params: { navigation: { s: { last_name_eq: 'Other' } } }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(landing_path)
    follow_redirect!
    expect(URI.parse(response.location).path).to eq(search_path)
    criteria = Rack::Utils.parse_nested_query(URI.parse(response.location).query)
    expect(criteria).to eq('s' => filter.stringify_keys, 'sort' => sort.deep_stringify_keys)

    get return_path, params: { navigation: { results: '1', s: { last_name_eq: 'Other' } } }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(census_search_path(year:, results: '1', s: { last_name_eq: 'Other' }))

    get search_path, params: { reset: '1' }
    get return_path
    expect(response).to redirect_to(landing_path)
  end

  it 'renders bare navigation links for an uncached public record with explicit criteria' do
    allow(DetailPages::Cache).to receive(:enabled?).and_return(false)
    get path, params: { navigation: { results: '1', s: filter, sort: } }

    nav = document.at_css('nav[aria-label="Record navigation"]')
    expect(nav.css('a').map { |link| link.text.strip }).to eq(['Previous', 'Return to search', 'Next'])
    expect(nav.css('a').map { |link| link['href'] }).to eq([
      previous_census_record_path(year: 1910, id: record.id),
      return_to_search_census_record_path(year: 1910, id: record.id),
      next_census_record_path(year: 1910, id: record.id)
    ])
  end

  it 'returns private locality controls with an ordinary PUT form and session-aware label' do
    selected = create(:locality)
    allow_any_instance_of(LocalitiesController).to receive(:allow_forgery_protection).and_return(true)
    return_path = census_record_path(year: 1910, id: record.id, navigation: { results: '1', s: filter, sort: })
    picker_path = picker_localities_path(return_to: return_path)
    headers = { 'Turbo-Frame' => 'header-locality-picker' }
    get picker_path, headers: headers

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('private', 'no-store')
    frame = document.at_css('turbo-frame#header-locality-picker')
    expect(frame['target']).to eq('_top')
    form = frame.at_css("form[method='post'][action='#{set_locality_path(selected)}']")
    params = form.css('input[type="hidden"]').to_h { |input| [input['name'], input['value']] }
    expect(params).to include('_method' => 'put', 'return_to' => return_path)
    expect(params['authenticity_token']).to be_present

    post(form['action'], params:)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(return_path)

    get picker_path, headers: headers
    frame = document.at_css('turbo-frame#header-locality-picker')
    expect(frame.at_css('[aria-current=true]').text.strip).to eq("#{selected.short_name} (current)")
    expect(frame.at_css("form[action='#{reset_localities_path}']")).to be_present
  end

  it 'applies record and census year authorization to details and navigation' do
    unreviewed = create(:census1910_record)
    disabled_year = create(:census1920_record, reviewed_at: Time.current)
    set_census_publication(1920, public: false)

    [unreviewed, disabled_year].each do |inaccessible|
      year = inaccessible.year
      id = inaccessible.id
      [census_record_path(year:, id:), previous_census_record_path(year:, id:), return_to_search_census_record_path(year:, id:),
       next_census_record_path(year:, id:)].each do |url|
        get url
        expect(response).to redirect_to(root_path)
      end
    end
  end

  it 'hides the linked building after its review is withdrawn' do
    building = create(:building, locality: record.locality, name: 'Brown House', reviewed_at: Time.current)
    record.update!(building:, street_name: 'Census Street')
    get path
    expect(document.at_css("a[href='#{building_path(building)}']").text).to eq('Brown House')

    building.update!(reviewed_at: nil)
    get path
    expect(response.body).to include('Census Street')
    expect(response.body).not_to include('Brown House')
  end

  it 'uses the fixed Census layout and omits the CMS action link' do
    Cms::Page.create!(controller: 'CensusRecords::MainController', action: 'show',
                      title: 'Census wrapper', template: '<aside>Census introduction</aside>{{content}}')
    expect(Cms::ApplicationPageLookup).not_to receive(:find)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('Census introduction')

    sign_in create(:administrator)
    [path, census_records_path(year: 1910)].each do |census_path|
      get census_path
      expect(response).to have_http_status(:ok)
      admin_links = document.css('#main-header a').map(&:text)
      expect(admin_links & ['Edit this Page', 'CMS this Page']).to be_empty
    end
  end

  it 'keeps Forge details embedded and preserves signed-in rendering' do
    get forge_census_record_path(jurisdiction: 'us', year: record.year, id: record.id)
    expect(response).to have_http_status(:ok)
    expect(document.at_css('main.forge-embedded-record')).to be_present
    expect(document.at_css('nav[aria-label="Record navigation"]')).to be_nil

    sign_in create(:administrator)
    get path
    expect(response).to have_http_status(:ok)
    expect(document.at_css('.census-record-actions a:has(.fa-pencil)')).to be_present
    expect(document.at_css('nav[aria-label="Record navigation"]')).to be_present
  end
end
