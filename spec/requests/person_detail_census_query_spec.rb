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

  it 'reuses one prepared Census statement across people with different links' do
    set_census_publication(1910, public: true)
    records = [person, create(:person)].map do |owner|
      create(:census1910_record, person: owner, reviewed_at: Time.current)
    end
    statements = []
    capture = lambda do |event|
      statements << event.payload[:statement_name] if event.payload[:name] == 'Person Census appearances'
    end

    Person.with_connection do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        records.each do |record|
          get person_path(record.person_id)
          expect(response).to have_http_status(:ok)
          links = response.parsed_body.css('.person-census-entry a:contains("View census record")')
          expect(links.map { |link| link['href'] }).to eq([polymorphic_path(record)])
        end
      end
    end

    expect(statements.size).to eq(2)
    expect(statements.first).to be_present
    expect(statements.last).to eq(statements.first)
  end

  it 'orders tied household lines by record ID in both cards and the linked comparison' do
    set_census_publication(1910, public: true)
    sheet = { locality: create(:locality), family_id: '7', enum_dist: '2', reviewed_at: Time.current }
    create(:census1910_record, **sheet, person:, line_number: 1, relation_to_head: 'Head')
    peers = [4, 3, 2].map do |line|
      create(:census1910_record, **sheet, person: create(:person), line_number: line, relation_to_head: 'Son')
    end
    # A correction can leave two rows at the same sheet position.
    peers.first.update!(line_number: 3)

    page = fetch_page
    expected = [peers.last, peers.first, peers.second].map { |row| person_path(row.person_id) }
    expect(page.css('.person-census-entry details a').map { |link| link['href'] }).to eq(expected)
    expect(page.css('#person-census-table table').last.css('tbody a').map { |link| link['href'] }).to eq(expected)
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
