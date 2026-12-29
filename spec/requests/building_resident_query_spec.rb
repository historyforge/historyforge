# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building detail resident queries', type: :request do
  include CensusPublicationSettings

  let(:building) { create(:building, :reviewed) }

  def resident(year, owner: building, line: 1, reviewed: true)
    attrs = { building: owner, locality: owner.locality, family_id: '1', page_number: 1, page_side: 'A',
              line_number: line, first_name: 'Mary', last_name: 'Smith', reviewed_at: reviewed ? Time.current : nil }
    attrs[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
    attrs.merge!(relation_to_head: 'Head', enum_dist: '2') if year >= 1880
    create(:"census#{year}_record", **attrs)
  end

  def resident_links(owner)
    get building_path(owner)
    expect(response).to have_http_status(:ok)
    response.parsed_body.css('section[id^="building-census-"] tbody a[href^="/census/"]').pluck('href')
  end

  it 'reuses one prepared statement for all ten schedules in Census order, breaking ties by ID' do
    records = CensusYears::YEARS.map do |year|
      set_census_publication(year, public: true)
      resident(year)
    end
    later = resident(1950, line: 4)
    earlier = resident(1950, line: 3)
    tied = resident(1950, line: 5)
    tied.update!(line_number: 3)
    resident(1910, line: 2, reviewed: false)
    other = create(:building, :reviewed, locality: building.locality)
    other_record = resident(1910, owner: other, line: 6)
    queries = []
    capture = lambda do |event|
      queries << event.payload if event.payload[:sql].match?(/FROM "census_\d+_records"/)
    end

    Building.with_connection do
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        expect(resident_links(building)).to eq([*records, earlier, tied, later].map { |row| polymorphic_path(row) })
        expect(resident_links(other)).to eq([polymorphic_path(other_record)])
      end
    end
    expect(queries.size).to eq(2)
    expect(queries.first[:statement_name]).to be_present
    expect(queries.last[:statement_name]).to eq(queries.first[:statement_name])
  end

  it 'uses the currently published schedules after a publication change' do
    set_census_publication(1910, public: true)
    set_census_publication(1920, public: true)
    first = resident(1910)
    second = resident(1920)
    expect(resident_links(building)).to eq([polymorphic_path(first), polymorphic_path(second)])
    set_census_publication(1910, public: false, private: true)
    expect(resident_links(building)).to eq([polymorphic_path(second)])
  end
end
