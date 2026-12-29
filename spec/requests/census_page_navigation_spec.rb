# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census page navigation', :unverified, type: :request do
  include_context 'Verified visitor'
  include Devise::Test::IntegrationHelpers

  def navigation_queries
    queries = []
    capture = lambda do |*args|
      payload = args.last
      queries << payload[:sql] if payload[:name] == 'Search navigation'
    end
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { yield }
    queries
  end

  CensusYears.each do |year|
    it "seeks by page in both directions and wraps within the readable #{year} grid" do
      factory = :"census#{year}_record"
      side = 'A' unless [1850, 1860, 1870, 1950].include?(year)
      sheet = { locality: create(:locality), first_name: 'Jane', last_name: 'Smith', family_id: '1',
                page_number: 1, page_side: side, line_number: 1, reviewed_at: Time.current }
      sheet[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      sheet.merge!(relation_to_head: 'Head', enum_dist: '1') if year >= 1880

      first = create(factory, **sheet).id
      hidden = create(factory, **sheet, first_name: 'Sam', line_number: 2, reviewed_at: nil).id
      last = create(factory, **sheet, page_number: 2).id
      # Tied page keys in distinct localities sort by ID.
      second = create(factory, **sheet, locality: create(:locality)).id
      search = CensusRecordSearch.generate(year:, user: nil)
      expect(search.scoped.pluck(:id)).to eq([first, second, last])
      expect(search.adjacent_record_id(hidden, :next_id)).to be_nil
      queries = navigation_queries do
        get next_census_record_path(year:, id: first)
        expect(response).to redirect_to(census_record_path(year:, id: second))
        get previous_census_record_path(year:, id: last)
        expect(response).to redirect_to(census_record_path(year:, id: second))
        get previous_census_record_path(year:, id: first)
        expect(response).to redirect_to(census_record_path(year:, id: last))
        get next_census_record_path(year:, id: last)
        expect(response).to redirect_to(census_record_path(year:, id: first))
      end
      expect(queries).to match([include(') > ROW('), include(') < ROW('), include(') < ROW('), include(') > ROW(')])
    end
  end

  it 'orders wards, numeric and original districts and missing values like the grid' do
    rows = [[nil, '1'], [0, 'A'], [0, '10A'], [0, '10'], [0, '2']].map do |ward, district|
      create(:census1910_record, ward:, enum_dist: district, reviewed_at: Time.current)
    end
    search = CensusRecordSearch.generate(year: 1910, user: nil)
    expect(search.scoped.pluck(:id)).to eq(rows.reverse.map(&:id))
    rows.each_cons(2) do |later, earlier|
      expect(search.adjacent_record_id(earlier.id, :next_id)).to eq(later.id)
      expect(search.adjacent_record_id(later.id, :previous_id)).to eq(earlier.id)
    end
  end

  it 'respects ownership at wraparound and seeks for an explicit ascending page sort' do
    user = create(:active_user)
    create(:census1910_record, reviewed_at: nil)
    own = create(:census1910_record, created_by: user, reviewed_at: nil)
    public_row = create(:census1910_record, reviewed_at: Time.current)
    get next_census_record_path(year: 1910, id: public_row.id)
    expect(response).to redirect_to(census_record_path(year: 1910, id: public_row.id))
    sign_in user
    navigation = { results: '1', sort: { '0' => { colId: 'census_scope', sort: 'asc' } } }
    queries = navigation_queries do
      get next_census_record_path(year: 1910, id: public_row.id, navigation:)
      expect(response).to redirect_to(census_record_path(year: 1910, id: own.id, navigation:))
    end
    expect(queries).to match([include(') > ROW(')])
  end

  it 'restores a saved filter on a bare link and respects an explicit descending page sort' do
    verify_visitor
    first = create(:census1910_record, last_name: 'Bell', reviewed_at: Time.current)
    create(:census1910_record, last_name: 'Hill', reviewed_at: Time.current)
    match = create(:census1910_record, last_name: 'Bell', reviewed_at: Time.current)
    last = create(:census1910_record, last_name: 'Reed', reviewed_at: Time.current)
    criteria = { s: { last_name_eq: 'Bell' } }
    get census_search_path(year: 1910, **criteria)
    expect(response).to have_http_status(:ok)
    get next_census_record_path(year: 1910, id: first.id)
    expect(response).to redirect_to(census_record_path(year: 1910, id: match.id, navigation: criteria.merge(results: '1')))

    navigation = { results: '1', sort: { '0' => { colId: 'census_scope', sort: 'desc' } } }
    get next_census_record_path(year: 1910, id: first.id, navigation:)
    expect(response).to redirect_to(census_record_path(year: 1910, id: last.id, navigation:))
  end

  it 'limits navigation to a summary row or quick filter even without ordinary search fields' do
    first = create(:census1910_record, race: 'B', reviewed_at: Time.current)
    create(:census1910_record, race: 'W', building: create(:building, :reviewed), reviewed_at: Time.current)
    last = create(:census1910_record, race: 'B', reviewed_at: Time.current)

    [{ summary_rows: { race: 'value:Black' } }, { scope: 'unhoused' }].each do |criteria|
      navigation = criteria.merge(results: '1')
      get next_census_record_path(year: 1910, id: first.id, navigation:)
      expect(response).to redirect_to(census_record_path(year: 1910, id: last.id, navigation:))
    end
  end

  it 'keeps the selected locality even without explicit search criteria' do
    locality = create(:locality)
    first = create(:census1910_record, locality:, reviewed_at: Time.current)
    create(:census1910_record, reviewed_at: Time.current)
    last = create(:census1910_record, locality:, reviewed_at: Time.current)
    put set_locality_path(locality)
    get next_census_record_path(year: 1910, id: first.id)
    expect(response).to redirect_to(census_record_path(year: 1910, id: last.id))
  end
end
