# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census facet drill-downs', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers

  before { sign_in create(:active_user) }

  it 'excludes property sentinels while preserving 999 as a recorded amount and narrowing a cross-tab cell' do
    set_census_publication(1860, public: true)
    locality = create(:locality)
    locality.census_coverages.create!(census_year: 1860, expected_records: 8,
                                      target_basis: 'Published population', source: 'Census Table 1')
    attributes = { locality:, page_number: 1, county: 'Tompkins', state: 'New York',
                   post_office: 'Ithaca', family_id: '1', first_name: 'Martha',
                   last_name: 'Miller', occupation: 'None', reviewed_at: Time.current }
    black = create(:census1860_record, **attributes, line_number: 1, race: 'B', home_value: 999)
    create(:census1860_record, **attributes, line_number: 2, family_id: '2', race: 'W', home_value: 999)
    create(:census1860_record, **attributes, line_number: 3, family_id: '3', race: 'B', home_value: 0)
    unknown = create(:census1860_record, **attributes, line_number: 4, family_id: '4',
                                         race: 'W', home_value: -1, personal_value: -1)
    create(:census1860_record, **attributes, line_number: 5, family_id: '5', race: 'B', home_value: nil)
    create(:census1860_record, **attributes, line_number: 6, family_id: '6', race: 'Mu', home_value: -1)
    create(:census1860_record, **attributes, line_number: 7, family_id: '7', race: 'W', home_value: -1, reviewed_at: nil)
    filters = { year: 1860, summary_locality: locality.id, s: { race_in: %w[B W] } }

    page = summary(**filters, facet: 'home_value', split_by: 'race', chart_mode: 'stacked')
    expect(footer_totals(page, split: true)).to include('Included in chart' => '3', 'Matching records' => '5')
    expect(chart_series(page).fetch('labels')).to eq(%w[0 999])
    expect(drill_into(page.at_css('a[aria-label="View records for 999 in Black"]'))).to eq([black.id])

    %w[home_value personal_value].each do |facet|
      page = summary(**filters, facet:)
      expect(footer_totals(page)).to include('Unknown' => '1', 'Matching records' => '5')
      expect(drill_into(page.at_css('a[aria-label="View records for Unknown"]'))).to eq([unknown.id])
    end
  end

  it 'combines 1950 infants recorded by birth month or age zero in one cross-tab cell' do
    set_census_publication(1950, public: true)
    locality = create(:locality)
    locality.census_coverages.create!(census_year: 1950, expected_records: 10,
                                      target_basis: 'Published population', source: 'Census Table 1')
    attributes = { locality:, page_number: 1, page_side: 'A', enum_dist: '1', family_id: '1',
                   relation_to_head: 'Head', first_name: 'Helen', last_name: 'Davis', reviewed_at: Time.current }
    infant_month = create(:census1950_record, **attributes, line_number: 1, sex: 'F', age: nil, birth_month: 2)
    infant_zero = create(:census1950_record, **attributes, line_number: 2, sex: 'F', age: 0)
    adult = create(:census1950_record, **attributes, line_number: 3, sex: 'M', age: 25)
    blank = create(:census1950_record, **attributes, line_number: 4, sex: 'F', age: nil, birth_month: nil)
    create(:census1950_record, **attributes, line_number: 5, family_id: '2', sex: nil, age: 0)
    filters = { year: 1950, facet: 'age', summary_locality: locality.id, s: { sex_in: %w[F M] } }

    page = summary(**filters, split_by: 'sex', chart_mode: 'stacked')
    expect(footer_totals(page, split: true)).to include('Included in chart' => '3', 'Matching records' => '4')
    series = chart_series(page)
    expect(series.fetch('labels')).to eq(['Under 1 year', '25 - 29'])
    expect(series.fetch('datasets').to_h { |dataset| dataset.values_at('label', 'data') })
      .to eq('Female' => [2, 0], 'Male' => [0, 1])
    expect(drill_into(page.at_css('a[aria-label="View records for Under 1 year in Female"]')))
      .to contain_exactly(infant_month.id, infant_zero.id)
    expect(drill_into(page.at_css('a[aria-label="View records for 25 - 29 in Male"]'))).to eq([adult.id])

    page = summary(**filters)
    expect(drill_into(page.at_css('a[aria-label="View records for Blank"]'))).to eq([blank.id])
  end

  it 'counts the shared birth month column once in a 1950 age cross-tab without coverage counts' do
    set_census_publication(1950, public: true)
    attributes = { locality: create(:locality), page_number: 1, page_side: 'A', enum_dist: '1', family_id: '1',
                   relation_to_head: 'Head', first_name: 'Helen', last_name: 'Davis', reviewed_at: Time.current }
    february = create(:census1950_record, **attributes, line_number: 1, age: nil, birth_month: 2)
    march = create(:census1950_record, **attributes, line_number: 2, age: nil, birth_month: 3)
    create(:census1950_record, **attributes, line_number: 3, age: 25, birth_month: nil)

    page = summary(year: 1950, facet: 'age', split_by: 'birth_month', chart_mode: 'stacked')

    expect(footer_totals(page, split: true)).to include('Included in chart' => '2', 'Matching records' => '3')
    expect(drill_into(page.at_css('a[aria-label="View records for Under 1 year in February"]'))).to eq([february.id])
    expect(drill_into(page.at_css('a[aria-label="View records for Under 1 year in March"]'))).to eq([march.id])
  end

  it 'treats the explicit Blank relationship as a blank response in its drill-down' do
    set_census_publication(1910, public: true)
    blank = create(:census1910_record, relation_to_head: 'Blank', reviewed_at: Time.current)
    create(:census1910_record, relation_to_head: 'Head', reviewed_at: Time.current)

    page = summary(year: 1910, facet: 'relation_to_head')
    expect(footer_totals(page)).to include('Included in chart' => '1', 'Blank' => '1', 'Matching records' => '2')
    link = page.at_css('tfoot a[aria-label="View records for Blank"]')
    filters = Rack::Utils.parse_nested_query(URI.parse(link['href']).query)
    expect(filters.fetch('summary_rows')).to eq('relation_to_head' => 'blank')
    expect(drill_into(link)).to eq([blank.id])
  end

  [[1900, :attended_school], [1900, :years_married], [1910, :years_married]].each do |year, facet|
    it "shows the 999 code as Unknown for #{year} #{facet} and drills to only that record" do
      set_census_publication(year, public: true)
      unknown = create(:"census#{year}_record", facet => 999, reviewed_at: Time.current)
      create(:"census#{year}_record", facet => 4, reviewed_at: Time.current)
      create(:"census#{year}_record", facet => nil, reviewed_at: Time.current)

      page = summary(year:, facet:)
      expect(footer_totals(page)).to include('Unknown' => '1', 'Blank' => '1', 'Included in chart' => '1')
      expect(footer_totals(page)).not_to have_key('Outside the chart range')
      expect(drill_into(page.at_css('a[aria-label="View records for Unknown"]'))).to eq([unknown.id])
    end
  end

  def summary(**filters)
    get census_summary_path(**filters)
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def footer_totals(page, split: false)
    page.css('tfoot tr').to_h do |row|
      cells = row.css('td')
      [row.at_css('th').text, (split ? cells.last : cells.first).text]
    end
  end

  def chart_series(page)
    chart = page.at_css('[data-controller="census-summary-chart"]')
    JSON.parse(chart['data-census-summary-chart-series'])
  end

  def drill_into(link)
    expect(link).to be_present
    get link['href']
    expect(response).to have_http_status(:ok)
    get response.parsed_body.at_css('#grid')['data-results-url']
    expect(response).to have_http_status(:ok)
    response.parsed_body.pluck('name').pluck('id')
  end
end
