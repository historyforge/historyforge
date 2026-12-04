# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::Summary do
  let(:locality) { create(:locality, name: 'City of Auburn') }

  def dwelling(number, **attributes)
    address = build(:address, house_number: number, prefix: nil, name: 'Oak', suffix: 'St', city: nil)
    create(:building, :reviewed, name: nil, locality:, addresses: [address], year_earliest: nil, year_latest: nil,
                                 building_type_ids: [], architects: [], frame_type_id: nil, lining_type_id: nil,
                                 stories: nil, **attributes)
  end

  def resident(year, building)
    create(:"census#{year}_record", building:, locality:, reviewed_at: Time.current)
  end

  def summarize(building)
    building.reload
    evidence = Buildings::LoadEvidence.new(building:, user: nil)
    described_class.call(building:, evidence:)
  end

  it 'omits a summary when the record only identifies a building' do
    result = summarize(dwelling('12'))

    expect(result).to have_attributes(paragraph: nil, source_links: [])
  end

  it 'keeps the construction and demolition date qualifications and the alternate address date' do
    building = dwelling('12', name: 'Oak Hall', year_earliest: 1881, year_earliest_circa: true,
                              year_latest: 1940, year_latest_circa: true)
    building.addresses.create!(house_number: '30', name: 'Pine', suffix: 'St', year: 1912)

    result = summarize(building)

    expect(result.paragraph).to start_with('Oak Hall at 12 Oak St in the City of Auburn')
    expect(result.paragraph).to include('built circa 1881 and demolished circa 1940', '30 Pine St recorded as of 1912')
    expect(result.source_links).to eq([{ label: 'Building details', url: '#building-details' }])

    building.update!(year_latest: nil)
    expect(summarize(building).paragraph).to include('demolished in an unknown year')
  end

  it 'counts residents by census year and identifies the evidence from the split predecessor' do
    predecessor = dwelling('10')
    building = dwelling('12', parent: predecessor, hive_year: 1920)
    2.times { resident(1910, predecessor) }
    resident(1920, building)
    resident(1930, building)
    resident(1920, predecessor)

    result = summarize(building)

    expect(result.paragraph).to start_with('12 Oak St in the City of Auburn')
    expect(result.paragraph).to include('1 resident in 1920 and 1 resident in 1930',
                                        'a predecessor at 10 Oak St, with 2 residents in 1910')
    expect(result.source_links.pluck(:url)).to eq(
      %w[#building-details #building-census-1910 #building-census-1920 #building-census-1930],
    )
  end

  it 'counts the earlier dwellings separately while citing a shared census year once' do
    building = dwelling('16')
    first = dwelling('12', combined_into: building, combined_year: 1920)
    second = dwelling('14', combined_into: building, combined_year: 1920)
    resident(1910, first)
    2.times { resident(1910, second) }
    resident(1920, building)

    result = summarize(building)

    expect(result.paragraph).to include('a predecessor at 12 Oak St, with 1 resident in 1910',
                                        'a predecessor at 14 Oak St, with 2 residents in 1910')
    expect(result.source_links.pluck(:url)).to eq(%w[#building-details #building-census-1910 #building-census-1920])
  end

  it 'updates the claims and sources when rows or their predecessor are no longer readable' do
    predecessor = dwelling('10')
    building = dwelling('12', parent: predecessor, hive_year: 1920)
    earlier = resident(1910, predecessor)
    later = resident(1920, building)

    expect(summarize(building).source_links.pluck(:url)).to include('#building-census-1910', '#building-census-1920')

    earlier.update!(reviewed_at: nil)
    result = summarize(building)
    expect(result.paragraph).not_to include('10 Oak St', '1910')
    expect(result.source_links.pluck(:url)).to eq(%w[#building-details #building-census-1920])

    earlier.update!(reviewed_at: Time.current)
    predecessor.update!(reviewed_at: nil)
    expect(summarize(building)).to eq(result)

    later.update!(reviewed_at: nil)
    expect(summarize(building)).to have_attributes(paragraph: nil, source_links: [])
  end
end
