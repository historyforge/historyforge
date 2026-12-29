# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person detail Census queries', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:person) { create(:person) }

  def fetch_page
    queries = []
    capture = lambda do |event|
      sql = event.payload[:sql]
      queries << sql if sql.match?(/FROM "census_\d+_records" WHERE [^=]*person_id"? = /)
    end
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { get person_path(person) }
    expect(response).to have_http_status(:ok)
    expect(queries.size).to eq(1)
    Nokogiri::HTML(response.body)
  end

  it 'loads all ten years together and preserves separate appearances in the same year' do
    locality = create(:locality)
    records = [1850, 1860, 1870, 1880, 1900, 1910, 1910, 1920, 1930, 1940, 1950].map.with_index do |year, index|
      set_census_publication(year, public: true)
      attributes = { person:, locality:, first_name: 'Abigail', last_name: 'Brown', family_id: '1',
                     page_number: 1, page_side: 'A', line_number: index + 1, reviewed_at: Time.current }
      attributes[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      attributes.merge!(relation_to_head: 'Head', enum_dist: '1') if year >= 1880
      create(:"census#{year}_record", **attributes)
    end

    links = fetch_page.css('.person-census-entry a:contains("View census record")')
    expect(links.map { |link| link['href'] }).to eq(records.map { |record| polymorphic_path(record) })
  end

  it 'shows a signed-in reader only their own unreviewed appearance' do
    creator = create(:active_user)
    set_census_publication(1910, public: true)
    own = create(:census1910_record, person:, created_by: creator, reviewed_at: nil)
    create(:census1910_record, person:, created_by: create(:active_user), reviewed_at: nil, line_number: 2)
    sign_in creator

    links = fetch_page.css('.person-census-entry a:contains("View census record")')
    expect(links.map { |link| link['href'] }).to eq([polymorphic_path(own)])
  end

  it 'uses even unreadable links to withhold Delete without querying each year again' do
    editor = create(:active_user)
    editor.add_role(Role.find_by(name: 'person record editor'))
    sign_in editor
    expect(fetch_page.css('.person-actions a:contains("Delete")')).not_to be_empty

    create(:census1910_record, person:, reviewed_at: nil)
    page = fetch_page
    expect(page.css('.person-census-entry')).to be_empty
    expect(page.css('.person-actions a:contains("Delete")')).to be_empty
  end
end
