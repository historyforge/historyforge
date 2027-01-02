# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GlobalSearch::Search, 'read permissions' do
  include CensusPublicationSettings

  let(:owner) { create(:active_user) }
  let(:other) { create(:active_user) }
  let(:schedule) { 'us_federal_1920' }

  before { set_census_publication(1920, public: false, private: true) }

  it 'checks ownership for keyword, partial, spelling and structured searches on a private schedule' do
    row = create(:census1920_record, first_name: 'Daisy', last_name: 'Drake', age: 42,
                                     occupation: 'Teacher', created_by: owner, notes: 'EditorialOnly')
    expect(described_class.call('Drake').hits).to be_empty
    expect(described_class.call('EditorialOnly', user: owner).hits).to be_empty
    [owner, other].each do |user|
      expected = user == owner ? [row] : []
      expect(described_class.call('Drake', user:).hits.map(&:record)).to eq(expected)
      expect(described_class.call('D Drak', partial_names: true, user:).hits.map(&:record)).to eq(expected)
      page = described_class.call('over 30', user:, filter: schedule, interpret: 'filters')
      expect(page.hits.map(&:record)).to eq(expected)
      suggestions = described_class.call('Drake teachre', user:).suggestions
      expect(suggestions).to eq(user == owner ? ['Drake teacher'] : [])
    end
    row.update!(created_by: other)
    expect(described_class.call('Drake', user: owner).hits).to be_empty
    expect(described_class.call('Drake', user: other).hits.sole.record).to eq(row)
  end

  it 'excludes unreadable drafts before counting and grants census takers access to other authors' do
    create_list(:census1920_record, 21, last_name: 'Drake', created_by: other)
    readable = create(:census1920_record, last_name: 'Drake', reviewed_at: Time.current)
    page = described_class.call('Drake', user: owner, filter: schedule)
    expect(page.hits.map(&:record)).to eq([readable])
    expect(page.total).to eq(1)
    expect(page.next_page).to be_nil
    taker = create(:census_taker)
    authorized = described_class.call('Drake', filter: schedule, user: taker)
    expect(authorized.total).to eq(22)
    expect(authorized.next_page).to eq(2)
    expect(described_class.call('Drake', filter: schedule, user: taker, page: 2).hits.size).to eq(2)
  end

  it 'uses the same building permissions for the name and its addresses' do
    building = create(:building, name: 'Quarry', created_by: owner)
    building.addresses.create!(house_number: '72', name: 'Willow')
    builder = create(:builder)
    ['Quarry', '72 Willow'].each do |query|
      expect(described_class.call(query, user: other).hits).to be_empty
      expect(described_class.call(query, user: owner).hits.sole.record).to eq(building)
      expect(described_class.call(query, user: builder).hits.sole.record).to eq(building)
    end
  end
end
