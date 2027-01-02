# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GlobalSearch::Search, 'street terms' do
  include CensusPublicationSettings

  it 'requires the direction between the number and street, even with a matching middle initial' do
    set_census_publication(1920, public: true)
    west = create(:census1920_record, first_name: 'Wilbur', middle_name: 'E', last_name: 'Worden',
                                      street_house_number: '319', street_prefix: 'W', street_name: 'State',
                                      street_suffix: 'St', reviewed_at: Time.current)
    expect(described_class.call('319 E State St').hits).to be_empty
    ['319 W. State St.', '319 West State Street', '319 west State', '319 State St'].each do |query|
      expect(described_class.call(query).hits.map(&:record)).to eq([west])
    end
  end

  it 'handles both long and short forms without rewriting existing rows or dropping the city' do
    building = create(:building, :reviewed, name: 'Warehouse')
    address = building.addresses.create!(house_number: '52', prefix: 'South', name: 'Lake', suffix: 'Avenue',
                                         city: 'Ithaca')
    expect(described_class.call('52 S Lake Ave').hits.sole.source).to eq(address)
    expect(described_class.call('South Lake Av. Ithaca').hits.sole.source).to eq(address)
    expect(described_class.call('South Lake Ave Dryden').hits).to be_empty
    expect(described_class.call('52 N Lake Ave').hits).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'ambiguous street suffixes' do
  include CensusPublicationSettings

  it 'keeps a suffix-like street name between the direction and the actual suffix' do
    set_census_publication(1920, public: true)
    create(:census1920_record, middle_name: 'E', street_house_number: '319', street_prefix: 'W',
                               street_name: 'Court', street_suffix: 'St', reviewed_at: Time.current)
    building = create(:building, :reviewed, year_earliest: 1890)
    address = building.addresses.create!(house_number: '319', prefix: 'E', name: 'Court', suffix: 'St')
    expect(described_class.call('319 E Court').hits.map(&:source)).to eq([address])
    expect(described_class.call('319 E Court St').hits.map(&:source)).to eq([address])
    expect(described_class.call('319 East Court Street').hits.sole.source).to eq(address)
    page = described_class.call('buildings on 319 East Court Street built before 1900',
                                filter: 'building', interpret: 'filters')
    expect(page.selected.reading.keywords).to be_empty
    expect(page.hits.sole.source).to eq(address)
  end

  it 'stops at West Avenue before a separate building name clause' do
    building = create(:building, :reviewed, name: 'Park')
    address = building.addresses.create!(house_number: '7', name: 'West', suffix: 'Ave')
    page = described_class.call('buildings on West Avenue named Park', filter: 'building', interpret: 'filters')
    expect(page.selected.address).to eq('west avenue')
    expect(page.selected.filters).to include('name_cont' => 'Park')
    expect(page.hits.sole.source).to eq(address)
  end
end

RSpec.describe GlobalSearch::Search, 'street corrections' do
  include CensusPublicationSettings

  it 'interprets a corrected direction the same way as the resulting search link' do
    set_census_publication(1920, public: true)
    create(:census1920_record, last_name: 'East', street_house_number: '319', street_prefix: 'W',
                               street_name: 'State', street_suffix: 'St', reviewed_at: Time.current)
    expect(described_class.call('319 Esat State St').suggestions).not_to include('319 East State St')
    create(:census1920_record, street_house_number: '319', street_prefix: 'East',
                               street_name: 'State', street_suffix: 'St', reviewed_at: Time.current)
    expect(described_class.call('319 Esat State St').suggestions).to include('319 East State St')
  end
end

RSpec.describe GlobalSearch::Search, 'incomplete names' do
  it 'matches parts in either order and middle initials on one spelling' do
    person = create(:person, first_name: 'Daisy', middle_name: 'Louise', last_name: 'Drake')
    variant = person.names.create!(first_name: 'Margaret', last_name: 'Snow')
    ['Dai Dra', 'Drak, Dai', 'D. L. Drak'].each do |query|
      page = described_class.call(query)
      expect(page.partial_names).to be(true)
      expect(page.hits.map(&:record)).to eq([person])
    end
    expect(described_class.call('Marg Sno').hits.sole.source).to eq(variant)
    expect(described_class.call('Marg Dra').hits).to be_empty
    expect(described_class.call('Dra Dra').hits).to be_empty
  end

  it 'keeps the apostrophe in an incomplete surname' do
    person = create(:person, first_name: 'Ada', last_name: "O'Brien")
    expect(described_class.call("Ad O'Bri").hits.sole.record).to eq(person)
  end

  it 'keeps exact results separate and never broadens an exhausted page' do
    exact = create(:person, first_name: 'Ann', last_name: 'Jones')
    longer = create(:person, first_name: 'Anne', last_name: 'Jones')
    expect(described_class.call('Ann Jones').hits.map(&:record)).to eq([exact])
    expect(described_class.call('Ann Jones', page: 2).hits).to be_empty
    expanded = described_class.call('Ann Jones', partial_names: true)
    expect(expanded.hits.map(&:record)).to contain_exactly(exact, longer)
  end
end

RSpec.describe GlobalSearch::Search, 'partial census names' do
  include CensusPublicationSettings

  it 'rejects initials alone and does not use a street as a name' do
    set_census_publication(1920, public: true)
    row = create(:census1920_record, first_name: 'Daisy', last_name: 'Harris', street_name: 'Drake',
                                     reviewed_at: Time.current)
    expect(described_class.call('Dai Drak', filter: 'census').hits).to be_empty
    expect(described_class.call('D Harr', filter: 'census').hits.sole.record).to eq(row)
    expect { described_class.call('D H', partial_names: true) }.to raise_error(GlobalSearch::Terms::Invalid)
    set_census_publication(1920, public: false)
    expect(described_class.call('D Harr').hits.select { |hit| hit.record == row }).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'spelling suggestions' do
  it 'offers a single insertion, deletion, substitution or transposition with the other term intact' do
    create(:person, first_name: 'Daisy', last_name: 'Drake')
    create(:person, first_name: 'David', last_name: 'Brake')
    %w[Drke Drakke Drxke Drkae].each do |word|
      page = described_class.call("Daisy #{word}")
      expect(page.hits).to be_empty
      expect(page.suggestions).to eq(['Daisy Drake'])
    end
    expect(described_class.call('Daisy Drake').suggestions).to be_empty
    expect(described_class.call('Daisy Drkae', filter: 'building').suggestions).to be_empty
    expect(described_class.call('Daisy Drkae', page: 2).suggestions).to be_empty
  end

  it 'limits the number of alternatives and requires real words rather than dictionary stems' do
    %w[Smith Smyth Smath Smuth].each { |name| create(:person, last_name: name) }
    suggestions = described_class.call('Smoth').suggestions
    expect(suggestions.size).to eq(3)
    expect(suggestions - %w[Smith Smyth Smath Smuth]).to be_empty
    create(:person, description: 'Bridges')
    expect(described_class.call('bridx').suggestions).not_to include('bridg')
  end
end

RSpec.describe GlobalSearch::Search, 'suggestion visibility' do
  include CensusPublicationSettings

  it 'requires visible, current ownership for an address and preserves the rest of a street query' do
    building = create(:building)
    address = building.addresses.create!(house_number: '302', prefix: 'E', name: 'State', suffix: 'St')
    text = '302 E Statte St'
    expect(described_class.call(text).suggestions).to be_empty
    building.update!(reviewed_at: Time.current)
    expect(described_class.call(text).suggestions).to eq(['302 E State St'])
    address.update_columns(building_id: create(:building).id)
    expect(described_class.call(text).suggestions).to be_empty
  end

  it 'offers work terms only for a reviewed row on an enabled public schedule' do
    set_census_publication(1920, public: false)
    row = create(:census1920_record, occupation: 'Teacher', last_name: 'Drake', reviewed_at: Time.current)
    expect(described_class.call('Drake teachre').suggestions).to be_empty
    set_census_publication(1920, public: true)
    expect(described_class.call('Drake teachre').suggestions).to eq(['Drake teacher'])
    row.update!(reviewed_at: nil)
    expect(described_class.call('Drake teachre').suggestions).to be_empty
  end
end
