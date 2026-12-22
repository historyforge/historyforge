# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Anonymous Census detail pages', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:record) { create(:census1910_record, reviewed_at: Time.current, first_name: 'Mabel', middle_name: nil, last_name: 'Brown') }
  let(:path) { census_record_path(year: 1910, id: record.id) }
  let(:filter) { { last_name_eq: 'Brown' } }
  let(:sort) { { '0' => { colId: 'id', sort: 'asc' } } }

  def document
    Nokogiri::HTML(response.body)
  end

  def get_fragment(fragment, url = path, **params)
    get url, params: params.merge(record_fragment: fragment),
             headers: { 'Turbo-Frame' => "census-record-#{fragment}" }
  end

  CensusYears.each do |year|
    it "renders the #{year} historical record in the initial HTML" do
      attributes = { locality: create(:locality), first_name: 'Abigail', last_name: 'Brown', family_id: '1',
                     page_number: 1, page_side: 'A', line_number: 1, reviewed_at: Time.current }
      attributes[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      attributes.merge!(relation_to_head: 'Head', enum_dist: '1') if year >= 1880
      census_record = create(:"census#{year}_record", **attributes)
      record_path = census_record_path(year:, id: census_record.id)
      get record_path

      expect(response).to have_http_status(:ok)
      expect(document.at_css('h1').text).to eq(CensusRecords::DisplayFields.new(census_record).name)
      expect(document.css('.card-header').map { |heading| heading.text.strip }).to include(a_string_ending_with('Census Scope'), 'Location')
      expect(document.at_css('turbo-frame#census-record-navigation')['src']).to be_nil
    end
  end

  it 'renders stable public HTML across search, locality, flash, and explicit navigation state' do
    other_locality = create(:locality)
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(true)
    get path

    expect(response).to have_http_status(:ok)
    html = document
    navigation = html.at_css('turbo-frame#census-record-navigation')
    localities = html.at_css('turbo-frame#census-record-localities')
    expect(navigation).to be_present
    expect(localities).to be_present
    expect(navigation['src']).to be_nil
    expect(localities['src']).to be_nil
    expect(html.at_css('h1').text).to eq('Brown, Mabel')
    expect(URI.parse(html.at_css('link[rel="canonical"]')['href']).request_uri).to eq(path)
    expect(html.at_css('meta[name^="csrf-"], input[name="authenticity_token"]')).to be_nil
    expect(html.at_css('#main-header').text).to include('Localities')
    expect(html.at_css("#main-header form[action='#{set_locality_path(other_locality)}']")).to be_nil
    expect(response.headers['Set-Cookie']).to be_nil

    fresh_body = response.body
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(false)
    put set_locality_path(other_locality)
    get census_search_path(year: 1910), params: { s: filter }
    get census_record_path(year: 1910, id: create(:census1910_record, locality: record.locality).id)
    expect(response).to redirect_to(root_path)
    allow_any_instance_of(CensusRecords::MainController).to receive(:allow_forgery_protection).and_return(true)

    expect(SearchNavigationNeighbors).not_to receive(:new)
    get path, params: { navigation: { results: '1', s: filter, sort: } }

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq(fresh_body)
    expect(response.headers['Set-Cookie']).to be_nil
  end

  it 'uses the same public document and private fragment for wildcard Accept headers' do
    get path
    public_html = response.body

    get path, headers: { 'Accept' => '*/*' }
    expect(response.body).to eq(public_html)

    get path, params: { record_fragment: 'navigation', navigation: { results: '1' } }, headers: { 'Accept' => '*/*' }
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(document.at_css('turbo-frame#census-record-navigation a')).to be_present
    expect(document.at_css('h1')).to be_nil
  end

  it 'uses default navigation when the frame has no usable criteria' do
    get_fragment 'navigation'

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    frame = document.at_css('turbo-frame#census-record-navigation')
    expect(frame['target']).to eq('_top')
    expect(frame.at_css('a[rel~="next"]')['href']).to eq(next_census_record_path(year: 1910, id: record.id))

    record
    get census_search_path(year: 1910), params: { s: filter, sort: }
    expect(response).to have_http_status(:ok)
    expect(cookies['hf_census_navigation_1910']).to eq('1')
    expect(cookies['hf_census_navigation_1920']).to be_nil

    expect(SearchNavigationNeighbors).not_to receive(:new)
    get_fragment 'navigation', navigation: { s: { last_name_eq: 'Other' } }
    frame = document.at_css('turbo-frame#census-record-navigation')
    expect(URI.parse(frame.at_css('a[rel~="next"]')['href']).path).to eq(next_census_record_path(year: 1910, id: record.id))
    return_link = frame.css('a').find { |link| link.text.strip == 'Return to search' }
    expect(Rack::Utils.parse_nested_query(URI.parse(return_link['href']).query)).to include('s' => filter.stringify_keys)

    get_fragment 'navigation', navigation: { results: '1', s: { last_name_eq: 'Other' } }
    frame = document.at_css('turbo-frame#census-record-navigation')
    link = frame.at_css('a[rel~="next"]')
    expect(Rack::Utils.parse_nested_query(URI.parse(link['href']).query).dig('navigation', 's')).to eq(
      'last_name_eq' => 'Other'
    )

    get_fragment 'navigation', navigation: { results: '1', scope: { invalid: '1' } }
    expect(document.at_css('turbo-frame#census-record-navigation a[rel~="next"]')['href']).to eq(
      next_census_record_path(year: 1910, id: record.id)
    )

    get census_search_path(year: 1910), params: { reset: '1' }
    expect(cookies['hf_census_navigation_1910']).to be_blank
  end

  it 'returns private locality controls with an ordinary PUT form and session-aware label' do
    selected = create(:locality)
    allow_any_instance_of(CensusRecords::FragmentsController).to receive(:allow_forgery_protection).and_return(true)
    allow_any_instance_of(LocalitiesController).to receive(:allow_forgery_protection).and_return(true)
    get_fragment 'localities'

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    frame = document.at_css('turbo-frame#census-record-localities')
    expect(frame['target']).to eq('_top')
    form = frame.at_css("form[method='post'][action='#{set_locality_path(selected)}']")
    params = form.css('input[type="hidden"]').to_h { |input| [input['name'], input['value']] }
    expect(params).to include('_method' => 'put', 'return_to' => path)
    expect(params['authenticity_token']).to be_present

    post(form['action'], params:)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(path)

    get_fragment 'localities'
    frame = document.at_css('turbo-frame#census-record-localities')
    expect(frame.at_css('[aria-current=true]').text.strip).to eq("#{selected.short_name} (current)")
    expect(frame.at_css("form[action='#{reset_localities_path}']")).to be_present
  end

  it 'applies the ordinary record and census year authorization to both fragments' do
    unreviewed = create(:census1910_record)
    disabled_year = create(:census1920_record, reviewed_at: Time.current)
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(false)

    %w[navigation localities].each do |fragment|
      get_fragment fragment, census_record_path(year: 1910, id: unreviewed.id)
      expect(response).to redirect_to(root_path)

      get_fragment fragment, census_record_path(year: 1920, id: disabled_year.id)
      expect(response).to redirect_to(root_path)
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
    expect(document.at_css('turbo-frame#census-record-navigation')).to be_nil

    sign_in create(:administrator)
    get path
    expect(response).to have_http_status(:ok)
    expect(document.at_css('.census-record-actions a:has(.fa-pencil)')).to be_present
    expect(document.at_css('turbo-frame#census-record-navigation')).to be_nil
  end
end
