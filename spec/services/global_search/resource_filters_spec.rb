# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GlobalSearch::Search, 'building years' do
  it 'keeps open intervals but rejects impossible and entirely unknown years in both searches' do
    standing = create(:building, :reviewed, year_earliest: 1900, year_latest: nil)
    lost = create(:building, :reviewed, year_earliest: nil, year_latest: 1900)
    create(:building, :reviewed, year_earliest: nil, year_latest: nil)
    create(:building, :reviewed, year_latest: nil).update_column(:year_earliest, 130)
    create(:building, :reviewed, year_earliest: nil).update_column(:year_latest, 9999)
    page = described_class.call('buildings as of 1900', filter: 'building', interpret: 'filters')
    grid = BuildingSearch.generate(params: { s: page.selected.filters }, list_ability: Ability.new(nil))
    expect(grid.results).to contain_exactly(standing, lost)
    expect(page.hits.map(&:record)).to contain_exactly(standing, lost)
  end
end

RSpec.describe GlobalSearch::Search, 'structured People' do
  def people(text)
    described_class.call(text, filter: 'person', interpret: 'filters').hits
  end

  it 'keeps name parts and keywords on one spelling and returns each owner once' do
    person = create(:person, first_name: 'Mary', last_name: 'West', birth_year: 1880)
    variant = person.names.create!(first_name: 'Maria', last_name: 'North')
    expect(people('people named North').sole.source).to eq(variant)
    expect(people('surname North born before 1900').sole.source).to eq(variant)
    expect(people('surname West forename Mary').sole.record).to eq(person)
    expect(people('surname North forename Mary')).to be_empty
    expect(people('Mary surname North')).to be_empty
    expect(people('Maria born before 1900').sole.source).to eq(variant)
    expect(people('surname West born after 1880')).to be_empty
  end

  it 'applies life years and sex with the same bounds as the People grid' do
    person = create(:person, sex: 'F', birth_year: 1879, death_year: 1940)
    create(:person, sex: 'F', birth_year: 1880, death_year: 1940)
    page = described_class.call('women born before 1880 died in 1940', filter: 'person', interpret: 'filters')
    expect(page.hits.map(&:record)).to eq([person])
    expect(PersonSearch.generate(params: { s: page.selected.filters }).results).to eq([person])
  end
end

RSpec.describe GlobalSearch::Search, 'structured Buildings' do
  it 'filters the same address and deduplicates before taking a page' do
    building = create(:building, :reviewed, stories: 2, year_earliest: 1892)
    address = building.addresses.create!(house_number: '52', name: 'Lake', suffix: 'St', year: 1895)
    building.addresses.create!(house_number: '87', name: 'Lake', year: 1905)
    building.addresses.create!(house_number: '99', name: 'Hill', year: 1910)
    create(:building, stories: 2, year_earliest: 1892)
    args = { filter: 'building', interpret: 'filters' }
    expect(described_class.call('buildings on Lake Street built in 1892', **args).hits.sole.source).to eq(address)
    expect(described_class.call('street Lake 52', **args).hits.sole.source).to eq(address)
    expect(described_class.call('street Lake 99', **args).hits).to be_empty
    page = described_class.call('street Lake built before 1900', **args)
    expect(page.total).to eq(1)
    expect(page.hits.map(&:record)).to eq([building])
    expect(described_class.call('public buildings 2 stories built in 1892', **args).hits.sole.record).to eq(building)
  end

  it 'respects the requested collection and refuses unsupported combinations' do
    expect(described_class.call('buildings built in 1900', filter: 'person').options).to be_empty
    expect(described_class.call('women over 30', filter: 'person').options).to be_empty
    expect(described_class.call('1920 census street Lake', filter: 'building').options).to be_empty
    expect { described_class.call('teachers', filter: 'building', interpret: 'filters') }
      .to raise_error(GlobalSearch::Terms::Invalid)
  end
end

RSpec.shared_context 'structured photograph filters' do
  def photo(date, **attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(date_text: date, reviewed_at: Time.current, created_by: create(:user),
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' }, **attributes)
    end
  end

  def matches(text)
    described_class.call(text, filter: 'photograph', interpret: 'filters').hits.map(&:record)
  end
end

RSpec.describe GlobalSearch::Search, 'structured Photographs' do
  include_context 'structured photograph filters'

  it 'includes estimates in comparisons and respects public access' do
    certain = photo('1954', date_year: '1954', caption: 'State Street')
    uncertain = photo('1954?', date_year: '1954', description: 'State Street')
    photo('11954', caption: 'State Street')
    photo('1954', date_year: '1954', caption: 'State Street', reviewed_at: nil)
    expect(matches('photos of State in 1954')).to contain_exactly(certain, uncertain)
    expect(matches('photographs before 1955')).to contain_exactly(certain, uncertain)
    expect(matches('photos after 1954')).to be_empty
    expect(matches('caption State Street in 1954')).to eq([certain])
    expect(matches('description State Street in 1954')).to eq([uncertain])
  end

  it 'matches every year in an estimated range and compares the entire period' do
    range = photo('ca. 1938-1940', date_type: :years, date_year: '1938', date_year_end: '1940')
    photo('1938-', date_type: :years, date_year: '1938')
    expect(matches('photos in 1938')).to eq([range])
    expect(matches('photos in 1939')).to eq([range])
    expect(matches('photos in 1940')).to eq([range])
    expect(matches('photos before 1940')).to be_empty
    expect(matches('photos after 1938')).to be_empty
    expect(matches('photos before 1941')).to eq([range])
    expect(matches('photos after 1937')).to eq([range])
  end

  it 'uses the recovered year even when the preserved label is a typo' do
    corrected = photo('9154', date_year: '1954')
    expect(matches('photos in 1954')).to eq([corrected])
    expect(matches('photos in 9154')).to be_empty
  end

  it 'never searches reviewer notes or terms copied from linked records' do
    asset = photo('1900', caption: 'Lake', notes: 'Secret')
    asset.people << create(:person, last_name: 'Hidden')
    expect(matches('photos of Secret')).to be_empty
    expect(matches('photos of Hidden')).to be_empty
    expect(matches('photos of Lake')).to eq([asset])
  end
end
