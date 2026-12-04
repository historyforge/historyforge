# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sourced building summaries', type: :request do
  it 'links stated facts and census counts to their evidence alongside the authored description' do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://public.example.test')
    building = create(
      :building, :reviewed,
      name: 'Cedar House',
      year_earliest: 1848,
      year_earliest_circa: true,
      year_latest: nil,
      year_latest_circa: true,
      description: '<p>Preservation volunteers documented the <strong>porch</strong>.</p>',
    )
    rows = 2.times.map { resident(1910, building) }

    page = building_page(building)
    description = page.at_css('#building-details + section[aria-labelledby="building-description-heading"]')
    expect(description).to be_present
    summary = description.at_css('#building-summary')
    expect(summary.text).to include('Cedar House', '1848', '1910')
    expect(page.at_css('#building-details').text).to include('1848 (ca.)', 'Yes, date unknown')
    expect(description.at_css('#building-description strong').text).to eq('porch')
    sources = description.at_css('#building-summary + #building-description + #building-summary-sources')
    expect(sources.at_css('a[href="#building-details"]')).to be_present

    citation = sources.at_css('a[href="#building-census-1910"]')
    expect(citation.text).to include('1910')
    section = page.at_css(citation['href'])
    expect(census_paths(section)).to match_array(rows.map { |row| polymorphic_path(row) })
  end

  it 'recalculates the summary and citations when the edited date or readable census evidence changes' do
    parent = create(:building, :reviewed, name: '115 Mechanic St')
    parent.addresses.first.update!(house_number: '115', prefix: nil, name: 'Mechanic', suffix: 'St', city: nil)
    child = create(:building, :reviewed, parent:, locality: parent.locality, hive_year: 1920, year_earliest: 1919)
    early = resident(1910, parent)
    later = resident(1920, child)

    page = building_page(child)
    expect(page.at_css('#building-summary').text).to include('115 Mechanic St', '1919')
    expect(census_paths(page.at_css('#building-census-1910'))).to eq([polymorphic_path(early)])
    expect(census_paths(page.at_css('#building-census-1920'))).to eq([polymorphic_path(later)])

    parent.update!(reviewed_at: nil)
    child.update!(year_earliest: 1921)
    page = building_page(child)
    summary = page.at_css('#building-summary')
    expect(summary.text).to include('1921')
    expect(summary.text).not_to include('115 Mechanic St', '1910', '1919')
    expect(page.at_css('#building-summary-sources a[href="#building-census-1910"]')).to be_nil
    expect(page.at_css('#building-census-1910')).to be_nil
    expect(census_paths(page.at_css('#building-census-1920'))).to eq([polymorphic_path(later)])
  end

  it 'keeps the authored description visible on a record with no facts to summarize' do
    building = create(
      :building, :reviewed,
      year_earliest: nil, year_latest: nil, stories: nil, building_type_ids: [],
      frame_type_id: nil, lining_type_id: nil, architects: [],
      description: '<p>A brief authored description.</p>',
    )

    page = building_page(building)
    expect(page.at_css('#building-summary')).to be_nil
    expect(page.at_css('#building-description').text).to include('A brief authored description.')
  end

  def building_page(building)
    get building_path(building)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def census_paths(section)
    section.css('a[href^="/census/"]').map { |link| link['href'] }
  end

  def resident(year, building)
    create(:"census#{year}_record", building:, locality: building.locality, reviewed_at: Time.current)
  end
end
